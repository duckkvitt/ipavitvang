import { Controller, Get, Header, Post, Req } from "@nestjs/common";
import { Request } from "express";
import jwt from "jsonwebtoken";
import { randomUUID } from "node:crypto";
import { RequireActor } from "../common/guard";
import { fail } from "../common/security";
import { Config } from "../config/config";
import { PrismaService } from "../prisma/prisma.service";
import { SessionsService } from "../sessions/sessions.service";
import { PolicyService } from "../settings/policy.service";
import { RateService } from "../redis/rate.service";
import { usable } from "../keys/rules";
import { requestedToolProduct } from "../keys/products";
import { audit } from "../audit/audit";

// Add this controller to AppModule. Existing global prefix, envelope, CSRF,
// rate limits and SessionGuard remain in effect. No payment or key rules change.
@Controller("auth")
export class NativeAuthController {
  constructor(
    private readonly sessions: SessionsService,
    private readonly db: PrismaService,
    private readonly config: Config,
    private readonly policies: PolicyService,
    private readonly rate: RateService,
  ) {}

  @Get("native-capabilities")
  @Header("Cache-Control", "no-store")
  capabilities() {
    return { protocol: 1, product: "FULL", independentGameSession: true };
  }

  @Post("game-session")
  @Header("Cache-Control", "no-store")
  @RequireActor("user")
  async gameSession(@Req() request: Request) {
    const actor = request.actor!;
    if (actor.kind !== "user" || actor.purpose !== "TOOL" ||
        actor.keyProduct !== "FULL" || requestedToolProduct(request) !== "FULL")
      fail("TOOL_SESSION_REQUIRED", "Cần đăng nhập bằng key Full trong app trước khi patch.", 403);
    await this.rate.hit("native-game-session", actor.sessionId, 3);
    const ticket = await this.db.$transaction(async (tx) => {
      // Same owner lock used by login/reset. Re-read key/user/session under lock
      // so a key reset, account lock or logout cannot race session creation.
      await tx.$queryRaw`SELECT id FROM users WHERE id=${actor.id} FOR UPDATE`;
      await tx.$queryRaw`SELECT id FROM sessions WHERE id=${actor.sessionId} FOR UPDATE`;
      const parent = await tx.sessions.findUnique({ where: { id: actor.sessionId } });
      if (!parent || parent.revoked_at || parent.expires_at <= new Date() ||
          parent.user_id !== actor.id || parent.authenticated_key_id !== actor.keyId ||
          parent.purpose !== "TOOL")
        fail("INVALID_SESSION", "Phiên đăng nhập đã kết thúc.", 401);
      const key = await tx.access_keys.findUnique({ where: { id: actor.keyId }, include: { users: true } });
      usable(key, key?.users);
      if (key.user_id !== actor.id || key.product !== "FULL" || !key.used_at)
        fail("KEY_PRODUCT_REQUIRED", "Cần key Full đã đăng nhập đầy đủ.", 403);
      const created = await this.sessions.createIn(tx, "user", actor.id, key.id, "TOOL");
      await audit(tx, "NATIVE_GAME_SESSION_CREATED", actor, "SESSION", created.actor.sessionId,
        { parentSessionId: actor.sessionId });
      return created;
    }, { timeout: 20000 });
    const policy = await this.policies.get();
    const ttl = Math.max(1, Math.min(policy.accessTokenTtl,
      Math.floor((ticket.expires.getTime() - Date.now()) / 1000)));
    const access = jwt.sign({ sid: ticket.actor.sessionId, kind: "user" }, this.config.jwtSecret, {
      algorithm: "HS256", subject: ticket.actor.id, issuer: "webkey-api",
      audience: "webkey-portal", expiresIn: ttl, jwtid: randomUUID(),
    });
    // Body is intentionally compatible with the ORIGINAL R8 Lua session file.
    // Do not call finishCreation here: its Set-Cookie would replace app cookies.
    return {
      version: 2, apiBase: "https://thiepmoicuoi.click/api",
      uid: ticket.actor.id, keyId: ticket.actor.keyId,
      cookies: { wk_user_access: access, wk_user_refresh: ticket.raw },
    };
  }
}

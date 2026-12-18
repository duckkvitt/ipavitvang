# WebKey native integration

`native-auth.controller.ts` là controller bổ sung cho backend hiện tại tại `F:\webthuy\SWD\webkey`. Đây là mã nguồn để review; chưa được triển khai.

- Dùng global prefix `/api`, envelope JSON, CSRF middleware, `SessionGuard`, `usable`, rate limit và audit hiện có.
- Chỉ phiên `TOOL`, key `FULL`, đã dùng qua login, thuộc đúng người dùng và còn hoạt động mới tạo được phiên riêng.
- Không thay đổi single-use marker, cookie đăng nhập app hoặc các endpoint cũ.
- Cookie phiên mới chỉ trả trong body của request đã xác thực, với `Cache-Control: no-store`; không ghi vào audit.
- Phiên riêng tuân thủ kiểm tra key/tài khoản/reset/thu hồi gốc. Đăng xuất app không tự thu hồi phiên riêng; dùng cơ chế khóa/thu hồi key hiện có khi cần dừng toàn bộ quyền.

Xem README gốc và `scripts/integrate_backend.py --help` để tạo bản kiểm tra hoặc áp dụng vào checkout backend. Không chép `.env`, `private-data` hay thông tin ký app vào dự án này.

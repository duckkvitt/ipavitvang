import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct VitvangHomeView: View {
    @StateObject private var store = VitvangStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var key = ""
    @State private var chooseFolder = false
    @State private var confirmPatch = false
    @State private var confirmRestore = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ipavitvang").font(.largeTitle.bold())
                        Text("VitvangR8 · Thư mục được cấp quyền").foregroundStyle(.secondary)
                    }.padding(.vertical, 12)
                    Label(store.message, systemImage: store.authorized ? "checkmark.shield.fill" : "lock.shield")
                        .textSelection(.enabled)
                    if store.busy { ProgressView("Đang xử lý…") }
                }
                if !store.authorized {
                    Section("Đăng nhập bằng key Full 10.000đ") {
                        if store.hasSession {
                            Button("Kiểm tra phiên đã lưu") { Task { await store.check() } }
                        } else {
                            SecureField("Nhập key đã mua", text: $key)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .privacySensitive()
                            Button("Xác minh và đăng nhập") {
                                let submitted = key; key = ""
                                Task { await store.login(submitted) }
                            }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Link("Mua / quản lý key trên web", destination: VitvangConfiguration.purchaseURL)
                    }
                }
                if store.authorized || store.applied {
                    Section("Thư mục tài nguyên") {
                        Label(store.folderName, systemImage: "folder")
                        Button("Chọn thư mục trong Tệp") { chooseFolder = true }
                        Text("Chọn thư mục chứa Resources/1.64.1. App chỉ ghi trong thư mục bạn cấp quyền; không truy cập vùng dữ liệu riêng của game gốc.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if store.authorized {
                            Button("Patch VitvangR8 vào thư mục đã chọn") { confirmPatch = true }
                                .disabled(!store.canPatch)
                        }
                        if store.applied {
                            Button("Khôi phục dữ liệu trước khi patch", role: .destructive) { confirmRestore = true }
                                .disabled(!store.canRestore)
                        }
                    }
                }
                if store.hasSession {
                    Section {
                        Button("Đăng xuất ipavitvang", role: .destructive) { Task { await store.logout() } }
                    }
                }
                Section("Thông tin") {
                    Text("Base định dạng và sao lưu: 3105. Chức năng: VitvangR8 của vitduck.")
                    Link("Mã nguồn 3105 · GPL-3.0", destination: URL(string: "https://github.com/YangJiiii/3105")!)
                    Text("Bản này chỉ dùng quyền thư mục do iOS cấp, không kế thừa cơ chế truy cập hệ thống của 3105. Mã nguồn chỉnh sửa, LICENSE và THIRD_PARTY_NOTICES.md được cung cấp cùng dự án.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(store.busy)
            .navigationTitle("ipavitvang")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let folder): store.selectFolder(folder)
                case .failure: store.message = "Chưa chọn được thư mục. Mở Tệp và cấp quyền lại."
                }
            }
            .confirmationDialog("Patch vào thư mục đã chọn?", isPresented: $confirmPatch, titleVisibility: .visible) {
                Button("Đã đóng app dùng dữ liệu · Patch") { Task { await store.apply() } }
            } message: {
                Text("Sao lưu trước khi ghi 7 tệp R8 và phiên đã xác minh. Thư mục phải nằm trên thiết bị và tải đủ tệp gốc.")
            }
            .confirmationDialog("Khôi phục bản sao lưu?", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Đã đóng app dùng dữ liệu · Khôi phục", role: .destructive) { Task { await store.restore() } }
            }
            .onChange(of: scenePhase) { phase in store.setForeground(phase == .active) }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                    catch { break }
                    await store.tick()
                }
            }
        }
    }
}

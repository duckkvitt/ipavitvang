import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct VitvangHomeView: View {
    @StateObject private var store = VitvangStore()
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
                    Label(store.message, systemImage: store.applied ? "checkmark.circle" : "info.circle")
                        .textSelection(.enabled)
                    if store.busy { ProgressView("Đang xử lý…") }
                }
                Section("Thư mục tài nguyên") {
                    Label(store.folderName, systemImage: "folder")
                    Button("Chọn thư mục trong Tệp") { chooseFolder = true }
                    ForEach(store.choices, id: \.self) { path in
                        Button(path) { Task { await store.choose(path) } }
                    }
                    if store.applied {
                        Button("Khôi phục dữ liệu trước khi patch", role: .destructive) { confirmRestore = true }
                            .disabled(!store.canRestore)
                    } else {
                        Button("Patch VitvangR8") { confirmPatch = true }
                            .disabled(!store.canPatch)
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
            .task { await store.resumeFolder() }
            .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let folder): Task { await store.selectFolder(folder) }
                case .failure: store.message = "Chưa chọn được thư mục. Mở Tệp và cấp quyền lại."
                }
            }
            .confirmationDialog("Patch vào thư mục đã chọn?", isPresented: $confirmPatch, titleVisibility: .visible) {
                Button("Đã đóng app dùng dữ liệu · Patch") { Task { await store.apply() } }
            } message: {
                Text("Ứng dụng sẽ sao lưu rồi thay 7 tệp trong Resources/1.64.1. Hãy đóng ứng dụng đang dùng các tệp này.")
            }
            .confirmationDialog("Khôi phục bản sao lưu?", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Đã đóng app dùng dữ liệu · Khôi phục", role: .destructive) { Task { await store.restore() } }
            }
        }
    }
}

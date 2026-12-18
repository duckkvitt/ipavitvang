# ipavitvang R8 1.2

App mở thẳng màn hình chọn thư mục. Phần xác minh key do menu VitvangR8 trong game xử lý như bản gốc. Bản 1.2 không đăng nhập WebKey, không gọi API cấp phiên và không cần cài phần tích hợp backend của bản 1.0.

1. Cấp quyền qua Tệp cho thư mục dữ liệu hoặc thư mục cha. App tìm đủ 7 tệp trong `Resources/1.64.1` và nhớ vị trí cho lần mở sau. Nếu có nhiều thư mục con phù hợp, chọn một thư mục trong danh sách.
2. Đóng ứng dụng đang dùng dữ liệu, chọn **Patch VitvangR8** và xác nhận. Ứng dụng sao lưu trước khi ghi.
3. Để khôi phục, chọn lại đúng thư mục và bấm **Khôi phục dữ liệu trước khi patch**. Nếu tài nguyên đã thay đổi, ứng dụng sẽ dừng để tránh ghi đè.

App chỉ thao tác trên thư mục được iOS cấp quyền. Việc patch một bản sao không tự cập nhật dữ liệu riêng của game đã cài. Phiên do game quản lý được giữ nguyên, kể cả khi khôi phục bản sao lưu 1.0.

## Build

Trên macOS có Xcode, chạy `python3 scripts/test_swift.py` và `python3 scripts/build_ipa.py`. Workflow trong `.github/workflows/` chạy cùng các bước trên GitHub Actions. IPA arm64 cho iOS 17+ cần được ký trước khi cài. Bộ kiểm tra đối chiếu SHA-256 của dữ liệu R8 với `SOURCE_MANIFEST.json` và kiểm tra tách biệt phiên khi patch, hoàn tác và khôi phục. Chưa kiểm thử trên iPhone hoặc xác minh đăng nhập trực tiếp trong game.

Phần mô hình và giao dịch tệp sử dụng [3105](https://github.com/YangJiiii/3105), có chỉnh sửa cho phạm vi thư mục và khôi phục tài nguyên. Xem `LICENSE`, `THIRD_PARTY_NOTICES.md` và `SOURCE_MANIFEST.json`. Gói VitvangR8 của vitduck giữ nguyên 7 tệp gốc.

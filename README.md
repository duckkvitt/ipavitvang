# ipavitvang — VitvangR8 qua thư mục được cấp quyền

Dự án iOS trong thư mục này gồm đăng nhập WebKey, kiểm tra key Full và patch/khôi phục dữ liệu R8 trong thư mục người dùng chọn bằng ứng dụng Tệp. Không cần nhập mã chia sẻ `.3105`.

Đây là hướng **patch thư mục được iOS cấp quyền** mà bạn đã chọn. App không tự tìm hay ghi vào vùng dữ liệu riêng của game gốc, không chứa khai thác kernel/vượt sandbox của 3105. Nếu game không cung cấp thư mục qua Tệp, app này không mở được vùng dữ liệu riêng đó. Chọn một bản sao dữ liệu mà bạn quản lý hoặc thư mục được ứng dụng chủ động chia sẻ.

## Thành phần đã chuẩn bị

- `IpavitVang.xcodeproj`: app SwiftUI, bundle ID `com.vitduck.ipavitvang`, iOS 17 trở lên, iPhone/iPad.
- `ThreeOneOSFive/Vitvang`: màn hình đăng nhập, phiên trong Keychain, kiểm tra key trực tuyến và chọn thư mục.
- `ThreeOneOSFive/helpers/PatchProjectModels.swift` và `PatchTransaction.swift`: mô hình và giao dịch tệp từ base 3105, giữ cơ chế sao lưu, hoàn tác khi ghi lỗi và khôi phục.
- `VitvangR8.payload`: dữ liệu project lấy từ `D:\doan\Telegram Desktop\VitvangR8.3105`, giữ nguyên byte của cả 7 tệp. `SOURCE_MANIFEST.json` ghi SHA-256 để đối chiếu.
- `backend-integration`: bổ sung nhỏ cho WebKey hiện tại, cấp phiên riêng cho phần dữ liệu R8.
- `.github/workflows/build-ipavitvang.yml`: build IPA chưa ký bằng macOS/Xcode.

## Key 10.000đ và xác thực

App dùng máy chủ hiện có `https://thiepmoicuoi.click/api`, không tạo key hay tự mở quyền offline. Chỉ chấp nhận key `FULL`, `ACTIVE`, còn hiệu lực, thuộc tài khoản hoạt động, `current: true`, đã đăng nhập qua `/auth/login`. Key Skin/Camera hoặc phiên quản lý web `PORTAL` không mở chức năng patch.

Giá 10.000đ là tên gói theo yêu cầu. API hiện có chỉ thể hiện sản phẩm/quyền key, không cung cấp biên nhận thanh toán hoặc số tiền. Vì vậy việc chỉ cấp key Full sau khi mua gói 10.000đ vẫn thuộc quy trình bán/cấp key hiện tại; app không tự xác nhận chuyển khoản và không thay đổi quy trình đó.

Luồng sử dụng:

1. Mua/nhận key theo quy trình web hiện tại.
2. Mở ipavitvang, nhập key và đăng nhập. Key không được lưu dạng văn bản; cookie phiên được lưu trong Keychain trên thiết bị.
3. App kiểm tra key với máy chủ, kiểm tra lại khoảng 30 giây và đóng quyền khi không xác minh được. Phiên cho mỗi lần xác minh tối đa 45 giây, tính theo thời gian máy chủ và đồng hồ chạy của thiết bị.
4. Chọn thư mục **trên thiết bị** chứa `Resources/1.64.1`. Thư mục phải có đủ 7 tệp gốc đúng cấu trúc. Không chọn thư mục chia sẻ công khai hay đồng bộ đám mây vì dữ liệu phiên sẽ nằm cùng tài nguyên.
5. Đóng ứng dụng đang sử dụng dữ liệu, bấm patch và xác nhận.
6. App sao lưu rồi ghi 7 tệp R8 cùng một tệp phiên riêng. Nếu ghi lỗi hoặc hết lease giữa lúc ghi, giao dịch yêu cầu hoàn tác. Chức năng khôi phục dùng bản sao lưu trong vùng riêng của ipavitvang.

Menu R8 gốc không bị sửa bỏ xác minh key; vẫn tự kiểm tra phiên/quyền với máy chủ khi sử dụng. Phiên app và phiên dữ liệu R8 độc lập để tránh xung đột refresh token và quy tắc key chỉ đăng nhập lần đầu một lần. Đăng xuất ipavitvang kết thúc phiên app; khóa/thu hồi/reset key trên máy chủ vẫn là cơ chế dừng quyền của menu R8.

## Tích hợp backend trước khi dùng

**Chưa sửa hoặc triển khai máy chủ đang chạy.** Các thay đổi hiện nằm trong thư mục này. App kiểm tra endpoint khả năng hỗ trợ trước khi gửi key đăng nhập để tránh tiêu thụ key khi máy chủ chưa được tích hợp.

Hai endpoint mới:

| Endpoint | Chức năng |
| --- | --- |
| `GET /api/auth/native-capabilities` | Công bố protocol phiên riêng, không đăng nhập, không cấp quyền. |
| `POST /api/auth/game-session` | Yêu cầu phiên TOOL/Full hợp lệ và CSRF; cấp phiên TOOL độc lập với cùng chủ key. |

Endpoint thứ hai giữ các lớp kiểm tra hiện tại, đọc lại trạng thái tài khoản/key/phiên trong transaction và ghi audit không chứa token. Không sửa dấu key đã sử dụng, không thay đổi khóa/thu hồi/reset hay login cũ.

Tạo bản tích hợp để xem và kiểm tra, không thay đổi backend gốc:

```powershell
python scripts/test_backend.py F:\webthuy\SWD\webkey
```

Sau khi xem mã nguồn, áp dụng vào **bản checkout backend bạn chọn** bằng:

```powershell
python scripts/integrate_backend.py F:\webthuy\SWD\webkey --apply
```

Lệnh `--apply` chỉ chép controller và đăng ký vào `AppModule`; không deploy hoặc truy cập database. Sau đó cần chạy kiểm tra/build của backend và triển khai qua quy trình hiện có. Khi API hoặc domain đổi, cần cập nhật cả `VitvangConfiguration.apiBase`, controller và cấu hình runtime R8 tương ứng; không trỏ riêng một phía sang domain khác.

## Build IPA

Windows hiện tại không có Xcode, nên **chưa tạo IPA và chưa chạy thử trên iPhone**.

Trên Mac đã cài Xcode:

```bash
python3 scripts/verify_project.py
mkdir -p build
swiftc ThreeOneOSFive/Vitvang/VitvangPolicy.swift ThreeOneOSFive/helpers/PatchProjectModels.swift ThreeOneOSFive/helpers/PatchTransaction.swift tests/PolicyTests.swift -o build/policy-tests
build/policy-tests
python3 scripts/build_ipa.py
```

Nếu build thành công, đầu ra là `build/artifacts/ipavitvang_R8_FolderAccess_1.0_chua_ky.ipa`, kèm log build, báo cáo và SHA-256. IPA này cần được ký bằng hồ sơ/chứng chỉ hợp lệ trước khi cài. Bạn cũng có thể mở `IpavitVang.xcodeproj`, chọn team của mình và chạy trên thiết bị qua Xcode.

Để dùng GitHub Actions, đưa mã nguồn lên repository của bạn, vào **Actions → Build ipavitvang folder access IPA → Run workflow**, rồi tải artifact sau khi workflow thành công. Workflow không ký và không tự xuất bản ứng dụng. Mã nguồn trong ZIP đi kèm không chứa chứng chỉ, `.env`, dữ liệu riêng hay bản sao backend dùng để kiểm thử.

Phạm vi iOS ở đây là iOS 17+ cho app dùng API chọn thư mục công khai. Không áp dụng bảng tương thích các cơ chế truy cập hệ thống của bản 3105 đầy đủ cho bản này.

## Kết quả kiểm tra hiện tại

- Đối chiếu SHA-256 của 7 tệp R8: đạt; không đổi nội dung chức năng hay gate key trong payload.
- Kiểm tra các tệp tham chiếu trong project, không có thành phần truy cập chéo sandbox: đạt.
- TypeScript của bản backend tích hợp thử: đạt.
- 17 kiểm thử runtime backend: đạt, không dùng database hoặc key thật.
- Kiểm thử Swift về lease, sao lưu/rollback/restore và build IPA: đã chuẩn bị lệnh, **chưa chạy** do chưa có macOS/Xcode.
- Khả năng hoạt động của menu R8 trong game và trên iPhone: **chưa xác minh**.

## Nguồn và giấy phép

Phần mô hình/giao dịch tệp dựa trên [YangJiiii/3105](https://github.com/YangJiiii/3105), commit ghi trong `SOURCE_MANIFEST.json`. Giữ `LICENSE` GPL-3.0 và `THIRD_PARTY_NOTICES.md`; các tệp sửa/thêm cho app được cung cấp cùng mã nguồn dự án. Các tài liệu gốc tham khảo nằm trong `docs/upstream/`. Chức năng và dữ liệu VitvangR8 lấy từ gói bạn cung cấp của vitduck.

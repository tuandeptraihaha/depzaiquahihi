# TikVault — Backup & Restore TikTok cho iOS Jailbreak

Ứng dụng iOS (`TikVault.app`) cài đặt qua **Sileo / Zebra / Cydia**, hỗ trợ cả **RootHide** (`iphoneos-arm64e`), **Rootless** (Dopamine, palera1n — `iphoneos-arm64`) và **Rootful** (unc0ver, checkra1n — `iphoneos-arm`).

## Tính năng
- **Tự động quét** app TikTok chính (`com.zhiliaoapp.musically`, `com.ss.iphone.ugc.Aweme`) và các bản **TikTok Clone** (kèm chế độ *"Hiện tất cả app"* nếu bản clone đổi Bundle ID khác).
- **Sao lưu trọn vẹn**:
  - App Data Container (`Documents/`, `Library/`, tuỳ chọn bỏ qua `Library/Caches/` cho nhẹ)
  - App Group Containers liên quan của đúng app đó
  - Keychain items (token đăng nhập, phiên, định danh...)
- **Khôi phục (Restore)**: Tự tắt TikTok, khôi phục toàn bộ Data + App Groups + Keychain, cấp lại quyền `mobile:mobile`, làm mới `cfprefsd` và hỗ trợ mở lại TikTok ngay.
- **Xóa trắng (Wipe)**: Dọn sạch data + Keychain hiện tại của TikTok để đăng nhập tài khoản mới mà không ảnh hưởng các bản backup đã lưu.
- **Xuất / Nhập `.tvbak`**: Chia sẻ hoặc nhập file backup qua AirDrop, Tệp (Files), Telegram.

---

## Cách build file `.deb` và tạo nguồn Sileo tự động (Miễn phí qua GitHub)

Vì máy Windows không có sẵn Xcode/iOS SDK, dự án đã cấu hình sẵn **GitHub Actions** để tự động biên dịch cả 2 bản Rootless & Rootful và tạo nguồn Sileo trên GitHub Pages:

1. **Tạo một Repository mới trên GitHub** (ví dụ tên `tikvault-repo`, để **Public** để GitHub Pages miễn phí hoạt động).
2. **Đẩy toàn bộ mã nguồn** trong thư mục này lên nhánh `main` của repository đó.
3. Trên GitHub, vào **Settings → Pages → Build and deployment → Source**, chọn **GitHub Actions**.
4. Vào tab **Actions** trên GitHub, chạy lại (hoặc đợi) workflow **"Build TikVault & Publish Sileo Repo"** chạy xong (khoảng 2–3 phút).
5. Sau khi xong, link nguồn Sileo của bạn sẽ là:
   ```text
   https://<TEN_GITHUB_CUA_BAN>.github.io/<TEN_REPO>
   ```
6. Mở **Sileo** trên iPhone → tab **Nguồn (Sources)** → dấu **`+`** → dán link trên → tìm **TikVault** và cài đặt!
   *(Hoặc tải trực tiếp 2 file `.deb` trong phần Artifacts của tab Actions để cài bằng Filza / Sileo).*

---

## Lưu ý khi sử dụng
- Trước khi **Backup** hoặc **Restore** lần đầu cho một app TikTok (hoặc bản clone vừa cài), hãy **mở app TikTok đó ít nhất 1 lần** để iOS khởi tạo Data Container.
- Các bản backup được lưu tại `/var/mobile/Documents/TikVaultBackups/`.
- Khôi phục trên **cùng 1 thiết bị** để chuyển đổi qua lại nhiều tài khoản cho độ ổn định cao nhất. Khi chuyển sang máy khác, một số phiên có thể bị server TikTok kiểm tra lại thiết bị.

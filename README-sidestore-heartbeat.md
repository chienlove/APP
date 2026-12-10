# SideStore lockdown heartbeat (iOS 18 test build)

Mục đích: kiểm chứng giả thuyết SideStore cài IPA mới lỗi
`bundleID could not be found` vì không giữ phiên
`com.apple.mobile.heartbeat` trong lúc AFC chuyển IPA và
`installation_proxy` cài. Đây là bản thử nghiệm, không hứa chắc sửa được:
bằng chứng heartbeat hiện mạnh nhất trên iOS 16; trên iOS 18 của máy này
Refresh qua misagent vẫn chạy, nên nguyên nhân có thể nằm ở chỗ khác
(AFC ghi cụt, staging, App ID/profile, dung lượng).

## Nền đã ghim

- SideStore `613382511840fe3a8bcbb604eeb16edee492ce8e` (develop, 2026-12-06)
- minimuxer `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb`
- File vá: `Dependencies/minimuxer/DeviceGateway/idevice/IdeviceGateway.swift`,
  blob gốc `e9310d0` — trùng blob mà bản vá heartbeat của iosxqpa
  (iOS 16, đã chạy thật khi Refresh) dựa trên.

## Patch làm gì

Chỉ sửa một file trong minimuxer, backend mặc định `idevice`, chỉ đường
lockdown (pairing file lockdown; Remote Pairing không đổi):

1. Trước mọi dịch vụ lockdown qua `performWithEitherService`
   (misagent, AFC, installation_proxy, lockdownd, image mounter,
   house_arrest...) mở một thread heartbeat riêng nếu chưa có:
   nhận Marco, trả Polo, chờ Polo đầu tiên tối đa 8 giây rồi đi tiếp
   kể cả khi heartbeat lỗi (không làm hỏng đường đang chạy được).
2. Đếm số dịch vụ đang dùng (`heartbeatActiveServices`): heartbeat
   không hết hạn giữa chừng khi AFC chuyển IPA lớn hoặc
   installation_proxy chạy lâu hơn 60 giây — điểm yếu của bản vá
   chỉ-giữ-60-giây. Sau dịch vụ cuối, giữ thêm 60 giây.
3. `cleanup()` (đổi pairing, dừng gateway) tăng generation để thread
   cũ tự thoát sau Marco đang chờ; thread cũ không xóa trạng thái
   của phiên mới.
4. Log chẩn đoán: `lockdown heartbeat established, interval: N`,
   `lockdown heartbeat ready: true/false before AFC client/instproxy`.

Không vá backend `libimobiledevice` (đừng chọn backend đó; trên máy
này chọn nó từng làm SideStore crash).

## Build bằng GitHub Actions (không cần Mac)

Workflow `.github/workflows/build-sidestore-heartbeat.yml` dùng đúng
đường CI upstream: runner `xcode-27`, Xcode 27.2,
`brew install ldid xcbeautify`, checkout submodule đệ quy, rồi
`python3 scripts/ci/workflow.py build`
(= `make build` + `make fakesign` + `make ipa`). Không cần secret,
không deploy, không kxbuild.

Cách chạy: tạo một repo GitHub public (macOS runner miễn phí cho repo
public), đưa thư mục này lên (giữ nguyên `patches/` và
`.github/workflows/`), mở tab Actions → "Build SideStore (lockdown
heartbeat)" → Run workflow. Workflow tự kiểm tra commit minimuxer đã
ghim, `git apply --check` trước khi áp patch (sai nền là dừng, không
build bừa), build xong kiểm tra `CFBundleIdentifier` trong IPA và
upload artifact `SideStore-heartbeat-ipa` kèm sha256.

IPA xuất ra là bản fakesign như nightly chính thức: phải ký lại bằng
công cụ cài đặt (siboot Custom IPA / iloader) bằng cùng Apple ID.

## Cài thử trên máy (thận trọng)

1. Sao lưu trước: file pairing, chứng chỉ .p12 đã xuất, ghi lại
   bundle ID SideStore đang cài.
2. Ký/cài đè bằng siboot Custom IPA cùng Apple ID như lần cài
   SideStore đang chạy. Nếu bundle ID sắp cài khác bundle ID đang có
   thì dừng — cài khác ID là app mới, mất dữ liệu/pairing trong app.
   Không xóa SideStore cũ.
3. Bật LocalDevVPN, mở SideStore, Refresh trước để xác nhận không
   hồi quy, rồi cài một IPA nhỏ mới.
4. Đọc Debug Logs: cần thấy `lockdown heartbeat established` và
   `lockdown heartbeat ready: true before AFC client`, sau đó
   `sendIpaAfc() afc_file_write succeeded` và
   `installIpa() installation_proxy_install succeeded`.
   - Nếu heartbeat ready mà vẫn `bundleID could not be found`:
     giả thuyết heartbeat bị loại trừ phần lớn; log lúc đó mới chỉ
     đúng tầng lỗi tiếp theo (AFC ghi đủ byte chưa, staging path,
     profile/App ID).
   - Nếu `ready: false`: heartbeat không lập được trên iOS 18 này,
     cần log marco/connect failed để đi tiếp.

## Kiểm chứng tĩnh đã làm (chưa build, chưa chạy máy thật)

- Anchor patch khớp từng dòng file hiện tại tại các dòng 87–89,
  632–639; số dòng old/new của cả 3 hunk khớp thân hunk; ngoặc của
  phần thêm cân bằng.
- Mọi dịch vụ lockdown trong gateway đều qua
  `performWithEitherService` (không có đường tắt
  `performWithTcpService` nào khác ngoài chính heartbeat), nên AFC và
  installation_proxy chắc chắn đi qua điểm giữ heartbeat.
- YAML workflow parse được; các bước build sao đúng CI upstream
  (pr.yml/nightly.yml) trừ phần secret/deploy/metadata.

Chưa kiểm chứng: biên dịch Swift thật (chỉ CI mới biết), hành vi
heartbeat trên iOS 18, và việc cài IPA mới hết lỗi hay không.

## Giấy phép

SideStore/minimuxer là AGPL-3.0; patch này phái sinh từ bản vá
heartbeat của iosxqpa/SideStore (AGPL-3.0). Phân phối IPA build ra
thì phải kèm mã nguồn tương ứng.

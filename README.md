# ReelKit Mini cho Facebook iOS 579.0.0

Bản thử nghiệm cho build 1068430959, arm64, iOS 15.1 trở lên. Tệp gốc giữ nguyên. Bản đóng gói có chữ ký ad hoc cục bộ. Khi cài trên iPhone thông thường, cần ký lại ứng dụng, các framework, dylib và tiện ích mở rộng bằng chứng chỉ và hồ sơ cấp phép hợp lệ cho thiết bị. Bản này chưa được cài hoặc chạy trên iPhone. Việc ký lại có thể ảnh hưởng tới đăng nhập, thông báo, nhóm ứng dụng và tiện ích mở rộng. Không gửi thông tin tài khoản hay khóa ký cho người khác.

## Xem tiếp trong Facebook

- Đang xem Reel ở tab Reels, chọn tab khác như Bảng tin. Cửa sổ dọc xuất hiện ở góc dưới bên phải, phía trên thanh tab. Không cần bấm nút PiP trước. Nút loa điều khiển âm thanh trong cửa sổ. Nút × đóng cửa sổ mà không đổi tab.
- Chạm thân cửa sổ nhỏ để về tab ban đầu mà không yêu cầu tải lại. Nếu Facebook vẫn giữ đúng video, ReelKit yêu cầu tua đến mốc đang phát trong cửa sổ. Khi mã video khác, ReelKit bỏ qua thao tác tua để không làm thay đổi video khác.
- Bấm trực tiếp tab Reels từ tab khác để yêu cầu làm mới. Khi đang ở Reels, có thể kéo xuống để làm mới. Bấm lại tab đang chọn được giao cho hành vi gốc của Facebook.
- Nhấn giữ nút PiP trong Reels và bỏ chọn **Thu nhỏ khi đổi tab** để tắt cửa sổ tự động. Bộ lọc tự làm mới vẫn hoạt động.
- Cửa sổ nhỏ là tính năng trong ứng dụng. Khi chuyển sang ứng dụng khác, nó tạm dừng. PiP hệ thống vẫn là một lựa chọn riêng.

## Giới hạn và cách kiểm tra

Thử xem video A trên 10 giây, chuyển sang Bảng tin và một tab khác, chạm video nhỏ rồi kiểm tra ID và vị trí phát. Lặp lại với video B sau khi vuốt. Thử nút ×, loa, xoay màn hình, chuyển tab liên tiếp, bấm thẳng vào Reels và kéo xuống. Chưa thử trên iPhone. Kiểm thử trên Mac chỉ bao phủ logic điều hướng, điều kiện tua và các hàm giả lập.

Mini.m dùng AVPlayer riêng trong ứng dụng. Chỉ thử các URL HTTPS sẵn có từ trình phát hiện tại, ưu tiên SD, HD, HLS. Không lưu URL ra tệp. Có thể tốn thêm dữ liệu và âm thanh có thể trùng nếu tab đích tự phát video. Nếu không có luồng AVPlayer dùng được, cửa sổ chuyển thành nút quay về. Nếu thanh tab gốc bị ẩn hoặc thay thế, thao tác quay lại có thể không thực hiện được. Khi Facebook hủy màn hình, đổi tài khoản, iOS giải phóng bộ nhớ hoặc app bị tắt, danh sách cũ có thể mất. Không có chức năng khôi phục danh sách từ đĩa.

## Đối chiếu bổ sung cho bản Mini

- mini-methods.txt và mini-calls.txt chứa chữ ký và một số lệnh gọi trong FBSharedFramework có cùng mã băm với bản đầu. FBTabBar tại 0x50ac9c4 kiểm tra mục tại điểm chạm, sau đó gọi setSelectedItem:fromInternalSource: tại 0x50acaa0 và báo chọn tab ở 0x50acab0. Khi chạm cửa sổ, mã xác minh mục tại tâm nút đúng là tab gốc trước khi yêu cầu chọn.
- FBVideoHomeUnifiedPlayerViewController báo phát tại 0x12352dc và tiến độ tại 0x1238f00. FBVideoPlaybackController cung cấp currentVideoPlaybackItem, currentVideoTime và scrubToPlaybackTime:. willLeaveTab có lệnh tạm dừng tại 0x4f67f08. Vì vậy cửa sổ dùng trình phát riêng thay vì giữ nguyên lớp hiển thị bị tạm dừng.
- Refresh.m vô hiệu hóa các tác nhân tự làm mới riêng của Video Home liên quan đến chuyển tab, rời tab, vuốt và nền. Chúng có thể dùng chung với các bề mặt video khác. Không chặn phân trang hay thao tác kéo để làm mới. performPullToRefresh ở 0x4cbf998 gọi didPullToRefresh và refresh. Việc còn đường tự làm mới khác chưa thể loại trừ bằng phân tích tĩnh.
- MiniTests.c kiểm tra các quyết định điều hướng, mốc tua, điều kiện hiện cửa sổ. RefreshTests.m thay lớp thật bằng các lớp thử nghiệm, kiểm tra chặn làm mới khi rời hoặc chuyển tab và cho phép chọn lại hoặc kéo xuống. Tests.m kiểm tra bộ lọc. Chạy cả ba bằng bash test.sh.

## PiP hệ thống và bộ lọc quảng cáo

1. Mở Reels, phát một video thường. Nút PiP tròn nằm gần góc trên bên phải của trình phát toàn màn hình. Chạm để mở PiP. Kiểm tra video đang phát có đúng Reel khi ra màn hình chính, âm thanh và nút dừng. Thử lại sau khi vuốt sang Reel khác. Nếu không có trình phát sẵn sàng, nút hiển thị thông báo. Khi video đã vào PiP, dùng nút của hệ thống để trở về hoặc đóng.
2. Nhấn giữ nút rồi chọn **Ẩn quảng cáo** để xem bốn lựa chọn. Mặc định bật cả bốn. Dấu tích nghĩa là bộ lọc đang bật. Kiểm tra với nội dung mới tải sau khi đổi. Mục đã bị lọc có thể chỉ xuất hiện lại sau khi tải mới hoặc khởi động lại.
3. Kiểm tra bảng tin, Watch, Tin và chuỗi Reels có chuyển mục bình thường. Nếu mất nội dung hoặc đứng khi cuộn, thử tắt từng bộ lọc. Để hoàn tác hoàn toàn, trở về bản gốc. Không có chức năng gửi nhật ký, đọc phiên đăng nhập hoặc tải video ra ngoài.
4. Chưa xác minh tỉ lệ chặn trên thiết bị. Bộ lọc xử lý một số đường chèn nội dung. Quảng cáo có sẵn trong hình ảnh video, bài tài trợ không có dấu hiệu nhận biết, quảng cáo ở Marketplace hoặc cách phân phối mới có thể còn xuất hiện. Các yêu cầu quảng cáo có thể vẫn được gửi.

## Dữ liệu kiểm tra

- IPA nguồn, SHA-256 a0efb3c0b3344e7a76ed4e9f7d01132f8bc4218058efedfcfa3269d7aaa3e9eb
- FBSharedFramework, SHA-256 fd111ef9a045895427a430f054221b67c20fa1c6a24a0ddad6baf9c7519437c6
- Bản IPA bàn giao, SHA-256 6ac4cb1b0249e701dc0a6c75ba01d5e08477e2374c8019542d2aecee74bf644f
- REA inspect_artifact ev_0dece257a08272286c53d5157d088a7566ab5ed9291fbbdd90cb1ff2ea8463df. Bản tóm tắt ev_28ebbaf95f038392d3c82ae9e38d5b9343d7d877e12296cbf95b94978e0e4866. Phạm vi là danh mục IPA. Chữ ký hàm và luồng gọi dưới đây được kiểm tra riêng bằng bộ đọc metadata Objective-C và llvm-objdump trên FBSharedFramework. Đây là phân tích tĩnh.
- Đã biên dịch với SDK iPhoneOS 27, chạy kiểm thử giả lập các lớp Objective-C trên macOS, kiểm tra codesign --verify --strict với app và thư viện, đường dẫn nạp, CRC toàn bộ IPA và danh sách tệp thay đổi. Chỉ thay đổi Facebook và _CodeSignature/CodeResources, bổ sung Frameworks/ReelKit.dylib. Chưa kiểm tra kết nối dịch vụ Facebook hoặc độ ổn định trong ứng dụng.

## Các điểm tích hợp

| Phần | Bằng chứng tĩnh trong build 579 | Thiết kế |
| --- | --- | --- |
| PiP | FBShortsViewerVideoPlayerComponentController đọc enablePictureInPicture ở 0x11c2960 rồi có lệnh thiết lập PiP ở 0x11c2a1c. Trong hàm thiết lập có shared và enablePictureInPicture:isUserInitiated: ở 0x54add68 và 0x54adde0. | Bật cấu hình PiP, dùng trình phát hiện hành của Facebook. Kiểm tra phần cứng, trạng thái và videoPlayer. Bản 579 có forceStartPictureInPicture ở 0x3746238. Chỉ gọi khi chạm, đọc lại trạng thái sau 2 giây. Các cờ PiP dùng chung có thể ảnh hưởng video khác. |
| Reels | Sau _shouldSkipFragment:seedAdId: tại 0x4be544c và 0x51f0e6c, nhánh điều kiện có thể bỏ qua didReceiveAdFragment:. Có đường không qua bộ kiểm tra khi thiếu seed. Bộ đếm gọi _tryInsertAd ở 0x33145a8, hàm này đọc sponsoredData và adId ở 0x4ebbf40 và 0x4ebbf44. | Bỏ qua mảnh quảng cáo của FBShortsCustomAsyncAdsQueryController và ngăn FBSFDChainingAdFetchTrigger chèn quảng cáo. Yêu cầu bỏ qua quảng cáo giữa video trong PiP khi bật bộ lọc này. |
| Feed | Hai phương thức tạo đối tượng gọi initWithFBPandoTree: ở 0x778dc8 và 0x1799bd4. Tham số C++ được truyền gián tiếp bằng thanh ghi x2 trên arm64. | Lọc một lần sau khởi tạo với SPONSORED hoặc sponsoredData có giá trị. Không lọc theo chữ hiển thị. Tên trường phụ thuộc loại model và có thể thiếu. |
| Watch và Tin | FBVideoFeedAdsPool.insertedItems, các phương thức tải quảng cáo riêng của FBSnacksAdsPaginatingFetcher. | Trả mảng trống cho nhóm quảng cáo Watch. Bỏ qua một số lần tải quảng cáo Tin. Tham số organicConsumption là int trên bản này. |

## Dựng lại trên Mac có Xcode và Python 3

Chạy trong thư mục chứa mã. Đường dẫn đích phải chưa tồn tại. Thư viện biên dịch sẵn nằm tại build/ReelKit.dylib. Chỉ áp dụng cho IPA có đúng SHA-256 nguồn nêu trên.

```sh
bash test.sh
bash build.sh
python3 package.py /Users/wica/Downloads/fb.ipa ./Facebook-579-ReelKit-Mini.ipa
```

Tests.m dùng lớp giả để thử cả bật và tắt, dữ liệu rỗng, sai kiểu, ngoại lệ, chuyển tiếp hàm cũ, xung đột chữ ký hàm. Không mô phỏng giao diện UIKit, cây C++ thật hay luồng video. methods.txt và calls.txt ghi những mục chọn lọc. methods.py nhận đường dẫn FBSharedFramework, regex tên lớp, regex tùy chọn tên hàm. calls.py nhận đường dẫn đó và các khoảng địa chỉ dạng 0x54add0c:0x310. Hai công cụ này chỉ dùng cho bố cục Mach-O của bản đã xem.

## Đối chiếu mã công khai

- [Facebook Plus, PiP](https://github.com/shajon-dev/Facebook-Plus/blob/1c98963e81b7ad44c340acd0b15310ee590111aa/src/Features/Reels/FBPReelsPiP.m)
- [Facebook Plus, bộ lọc](https://github.com/shajon-dev/Facebook-Plus/blob/1c98963e81b7ad44c340acd0b15310ee590111aa/src/Features/Ads/FBPAdsHooks.xm) và [mô hình Feed](https://github.com/shajon-dev/Facebook-Plus/blob/1c98963e81b7ad44c340acd0b15310ee590111aa/src/Features/Feed/FBPFeedHooks.xm)
- [haoict/facebook-no-ads](https://github.com/haoict/facebook-no-ads/blob/master/Tweak.xm) dùng FBTree trên các phiên bản cũ.
- [Apple AVKit](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-in-a-custom-player)

ReelKit được viết riêng bằng Objective-C, dùng runtime của Apple. Không đóng gói tweak hoặc IPA tải từ các dự án trên.

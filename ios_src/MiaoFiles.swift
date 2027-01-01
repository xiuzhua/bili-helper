// 文件：打开、分享、删除、存相册、看剩余空间。
// 喵载自己的东西（登录、设置、数据库）在 Library 里，不许打开、分享出去，只放行缓存和「文件」App 里看得到的 Documents。
import Photos
import QuickLook
import UIKit

enum MiaoFiles {
  /// 每次更新，App 的文件夹都会换个地方，以前存着的完整路径就不对了。换成现在的位置再找
  static func now(_ p: String) -> String {
    let fm = FileManager.default
    if p.isEmpty || fm.fileExists(atPath: p) { return p }
    guard let r = p.range(of: "/Containers/Data/Application/") else { return p }
    let rest = p[r.upperBound...]  // 「一串编号/Documents/…」
    guard let slash = rest.firstIndex(of: "/") else { return p }
    let q = NSHomeDirectory() + String(rest[slash...])
    return fm.fileExists(atPath: q) ? q : p
  }

  /// 去掉 .. 和快捷方式以后真正的位置。文件还没有的话，按它上面已经有的那层文件夹算
  static func real(_ p: String) -> String {
    var cur = (p as NSString).standardizingPath
    var tail: [String] = []
    while true {
      if let c = realpath(cur, nil) {
        let base = String(cString: c)
        free(c)
        if tail.isEmpty { return base }
        return (base == "/" ? "" : base) + "/" + tail.reversed().joined(separator: "/")
      }
      let up = (cur as NSString).deletingLastPathComponent
      if up.isEmpty || up == cur { return p }
      tail.append((cur as NSString).lastPathComponent)
      cur = up
    }
  }

  private static func under(_ p: String, _ dir: String) -> Bool {
    (real(p) + "/").hasPrefix(real(dir) + "/")
  }

  private static func dir(_ d: FileManager.SearchPathDirectory) -> String? {
    NSSearchPathForDirectoriesInDomains(d, .userDomainMask, true).first
  }

  /// 能不能给用户打开、分享出去
  static func shareable(_ p: String) -> Bool {
    [dir(.cachesDirectory), dir(.documentDirectory), NSTemporaryDirectory()]
      .compactMap { $0 }
      .contains { under(p, $0) }
  }

  /// 在不在喵载自己的文件夹里
  static func inHome(_ p: String) -> Bool {
    under(p, NSHomeDirectory())
  }

  /// 返回删掉（或本来就不在）的个数。文件夹只删空的，和安卓一样
  static func delete(_ paths: [String]) -> Int {
    let fm = FileManager.default
    var n = 0
    for raw in paths {
      let p = now(raw)
      var isDir: ObjCBool = false
      if !fm.fileExists(atPath: p, isDirectory: &isDir) {
        n += 1
        continue
      }
      guard inHome(p) else { continue }
      if (isDir.boolValue ? rmdir(p) : unlink(p)) == 0 { n += 1 }
    }
    return n
  }

  static func freeBytes(_ path: String) -> NSNumber? {
    let fm = FileManager.default
    var u = URL(fileURLWithPath: path.isEmpty ? NSHomeDirectory() : now(path))
    // 文件夹还没建时往上找
    while !fm.fileExists(atPath: u.path) && u.path != "/" {
      u.deleteLastPathComponent()
    }
    if !inHome(u.path) { u = URL(fileURLWithPath: NSHomeDirectory()) }
    let v = try? u.resourceValues(forKeys: [
      .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
    ])
    if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return NSNumber(value: n) }
    if let n = v?.volumeAvailableCapacity, n > 0 { return NSNumber(value: n) }
    return nil
  }
}

/// 在喵载里直接看文件（系统的「快速查看」）；它看不了的，就弹分享让用户挑别的 App
@MainActor
final class MiaoPreview: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
  private static var live: [MiaoPreview] = []  // 系统不替我们留着，得自己拿住
  private let url: URL

  private init(_ url: URL) {
    self.url = url
    super.init()
  }

  /// 返回空串 = 成功，否则是错误说明
  static func open(_ raw: String) -> String {
    let p = MiaoFiles.now(raw)
    guard !p.isEmpty, FileManager.default.fileExists(atPath: p) else {
      return "文件不在了（可能被删了或移走了）"
    }
    guard MiaoFiles.shareable(p) else { return "这个文件在 App 私有目录里，不能打开" }
    let url = URL(fileURLWithPath: p)
    guard QLPreviewController.canPreview(url as NSURL) else { return share([p]) }
    guard let top = MiaoTop.controller() else { return "喵载还没准备好，等一下再点" }
    let me = MiaoPreview(url)
    let vc = QLPreviewController()
    vc.dataSource = me
    vc.delegate = me
    // 用 .fullScreen 的话底下的界面会被撤掉，Flutter 就以为喵载切到了后台（会停局域网传输、误弹「下载会先停一停」）
    vc.modalPresentationStyle = .overFullScreen
    vc.modalPresentationCapturesStatusBarAppearance = true
    live.append(me)
    top.present(vc, animated: true)
    return ""
  }

  static func share(_ raw: [String]) -> String {
    let files = raw.map { MiaoFiles.now($0) }.filter {
      !$0.isEmpty && FileManager.default.fileExists(atPath: $0) && MiaoFiles.shareable($0)
    }
    if files.isEmpty { return "文件都不在了，或在 App 私有目录里不能分享" }
    guard let top = MiaoTop.controller(), let view = top.view else {
      return "喵载还没准备好，等一下再点"
    }
    let vc = UIActivityViewController(
      activityItems: files.map { URL(fileURLWithPath: $0) }, applicationActivities: nil)
    // iPad 上它是个小气泡，不说从哪儿冒出来会闪退
    if let pop = vc.popoverPresentationController {
      pop.sourceView = view
      pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    top.present(vc, animated: true)
    return ""
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
    -> QLPreviewItem
  {
    url as NSURL
  }

  func previewControllerDidDismiss(_ controller: QLPreviewController) {
    MiaoPreview.live.removeAll { $0 === self }
  }
}

/// 存进系统相册。只要「添加」的权限，看不到用户原来的照片
enum MiaoPhotos {
  static func save(_ raw: String, video: Bool, _ r: Reply) {
    let p = MiaoFiles.now(raw)
    guard !p.isEmpty, FileManager.default.fileExists(atPath: p) else {
      return r.send("文件不在了（可能被删了或移走了）")
    }
    guard MiaoFiles.shareable(p) else { return r.send("这个文件在 App 私有目录里，不能存到相册") }
    let url = URL(fileURLWithPath: p)
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
      guard st == .authorized || st == .limited else {
        return r.send("没有存到相册的权限。到 设置 → 喵载 → 照片 里打开")
      }
      PHPhotoLibrary.shared().performChanges({
        if video {
          PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        } else {
          PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
        }
      }) { ok, e in
        r.send(ok ? "" : why(e, video))
      }
    }
  }

  private static func why(_ e: Error?, _ video: Bool) -> String {
    let code = (e as NSError?)?.code ?? 0
    switch code {
    case 3305: return "没存上：手机空间不够了"
    case 3310, 3311: return "没有存到相册的权限。到 设置 → 喵载 → 照片 里打开"
    case 3300, 3302, 3303, 3306:
      return video
        ? "相册不认这种视频。点「分享」→「存储到“文件”」也能留着"
        : "相册不认这种图片。点「分享」→「存储到“文件”」也能留着"
    default: return "没存上相册：\(e?.localizedDescription ?? "系统没说原因")（\(code)）"
    }
  }
}

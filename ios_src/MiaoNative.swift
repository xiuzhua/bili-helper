// 和 lib/native.dart 说话的地方，跟安卓的 MainActivity.kt 对着写：同样的名字、同样的参数、同样的回话。
// 慢的活放后台线程，回话一律在主线程，而且只回一次（回两次 Flutter 会直接闪退）。
import Flutter
import UIKit

/// 给 Dart 回话，只认第一次
final class Reply: @unchecked Sendable {
  private var cb: FlutterResult?
  private let lock = NSLock()

  init(_ cb: @escaping FlutterResult) {
    self.cb = cb
  }

  func send(_ v: Any?) {
    lock.lock()
    let f = cb
    cb = nil
    lock.unlock()
    guard let f = f else { return }
    if Thread.isMainThread {
      f(v)
    } else {
      DispatchQueue.main.async { f(v) }
    }
  }

  func fail(_ msg: String) {
    send(FlutterError(code: "ERR", message: msg, details: nil))
  }
}

/// 现在最上面的那个页面：弹预览、弹分享都从它出来
@MainActor
enum MiaoTop {
  static func controller() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
      ?? scenes.first
    // 键盘、系统弹窗有它们自己的窗口，不能从那上面弹
    let windows = (scene?.windows ?? []).filter {
      $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil
    }
    let window = windows.first { $0.isKeyWindow } ?? windows.first
    var vc = window?.rootViewController
    while let next = vc?.presentedViewController, !next.isBeingDismissed {
      vc = next
    }
    return vc
  }
}

@MainActor
final class MiaoNative: NSObject {
  static let shared = MiaoNative()

  private var channel: FlutterMethodChannel?
  private let worker = DispatchQueue(label: "miao.worker", qos: .userInitiated)

  func attach(_ messenger: FlutterBinaryMessenger) {
    MiaoNet.shared.start()
    // 系统收走界面又重开时会换一个 Flutter 进来，这里会再走一遍：新的还没在听，链接先留着等它来取
    dartReady = false
    NotificationCenter.default.removeObserver(self)
    // 下载时离开喵载再回来，要重新跟系统要时间
    NotificationCenter.default.addObserver(
      self, selector: #selector(back), name: UIApplication.didBecomeActiveNotification, object: nil)
    let ch = FlutterMethodChannel(name: "bili_helper/files", binaryMessenger: messenger)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      let r = Reply(result)
      guard let self = self else {
        r.fail("喵载正在关掉")
        return
      }
      self.handle(call.method, call.arguments as? [String: Any] ?? [:], r)
    }
  }

  private func bg(_ r: Reply, _ f: @escaping @Sendable () throws -> Any?) {
    worker.async {
      do {
        r.send(try f())
      } catch {
        r.fail(error.localizedDescription)
      }
    }
  }

  private func handle(_ name: String, _ a: [String: Any], _ r: Reply) {
    func str(_ k: String) -> String { a[k] as? String ?? "" }
    func list(_ k: String) -> [String] { a[k] as? [String] ?? [] }
    func num(_ k: String, _ d: Double) -> Double { (a[k] as? NSNumber)?.doubleValue ?? d }

    switch name {
    // ---- 文件 ----
    case "scan":
      r.send(true)  // iPhone 没有「让相册看到新文件」这回事，存相册走 saveToPhotos
    case "open":
      r.send(MiaoPreview.open(str("path")))
    case "share":
      r.send(MiaoPreview.share(list("paths")))
    case "delete":
      let paths = list("paths")
      bg(r) { MiaoFiles.delete(paths) }
    case "freeBytes":
      let path = str("path")
      bg(r) { MiaoFiles.freeBytes(path) }
    case "saveToPhotos":
      MiaoPhotos.save(str("path"), video: a["video"] as? Bool ?? false, r)

    // ---- 系统信息 ----
    case "device":
      r.send([
        "sdk": 0,
        "release": UIDevice.current.systemVersion,
        "brand": "Apple",
        "manufacturer": "Apple",
        "model": MiaoDevice.model(),
        "harmony": "",
        "abis": "arm64",
      ] as [String: Any])
    case "bootAt":
      r.send(MiaoDevice.bootAt())
    case "exits":
      r.send([Any]())  // 系统不给 App 看闪退记录
    case "metered":
      r.send(MiaoNet.shared.metered())
    case "codecs":
      bg(r) { MiaoDevice.codecs() }
    case "canDecode":
      let codec = str("codec")
      let hdr = a["hdr"] as? Bool ?? false
      bg(r) { MiaoDevice.canDecode(codec, hdr: hdr) }
    case "wallpaperColor", "volumeStep":
      r.send(nil)  // 系统不给
    case "pipSupported", "pipEnter":
      r.send(false)
    case "pipArm", "multicastLock", "secureScreen":
      r.send(nil)

    // ---- 朗读 ----
    case "ttsStatus":
      bg(r) { MiaoSpeech.status() }
    case "ttsToFile":
      MiaoSpeech.shared.toFile(
        str("text"), str("path"), rate: num("rate", 1), pitch: num("pitch", 1), r)

    // ---- 剪贴板：只问有没有换过、像不像链接，不去读，系统就不会弹「允许粘贴」 ----
    case "clipCount":
      r.send(UIPasteboard.general.changeCount)
    case "clipHint":
      MiaoClip.hint(r)

    // ---- 分享进来的链接 ----
    case "sharedText":
      dartReady = true
      let s = pendingShare
      pendingShare = nil
      r.send(s)

    // ---- 后台下载、通知 ----
    case "svcStart":
      svcOn = true
      beginTask()
      r.send("")
    case "svcUpdate":
      r.send(true)
    case "svcStop":
      svcOn = false
      // 紧跟着还有一条「下载完成」的通知要发，在后台时马上还给系统，通知可能还没发出去就被停住
      Task { @MainActor in
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if !self.svcOn { self.endTask() }
      }
      r.send(true)
    case "notifyResult":
      MiaoNotify.shared.post(str("title"), str("text"), str("path"))
      r.send(true)
    case "batteryIgnored":
      r.send(true)
    case "requestBattery":
      r.send("")
    case "launchManager":
      MiaoLinks.settings { r.send($0.isEmpty ? "app" : $0) }
    case "appSettings":
      MiaoLinks.settings { r.send($0) }

    // ---- 打开别的 App、登录 ----
    case "openLink":
      MiaoLinks.open(str("url"), r)
    case "biliConfirm":
      MiaoLinks.confirm(str("url"), r)
    case "webLogin":
      MiaoLinks.webLogin(r)
    case "webLogout":
      MiaoLinks.webLogout(r)

    // ---- 登录信息加密 ----
    case "secureOk":
      bg(r) { MiaoSecure.selfTest() }
    case "encrypt":
      let d = str("data")
      bg(r) { try MiaoSecure.encrypt(d) }
    case "decrypt":
      let d = str("data")
      bg(r) { try MiaoSecure.decrypt(d) }

    default:
      r.send(FlutterMethodNotImplemented)
    }
  }

  // ---------------- 分享进来的链接 ----------------

  private var pendingShare: String?
  private var dartReady = false  // Dart 来取过一次，说明它已经在听了

  nonisolated static func arrived(_ urls: [URL]) {
    let texts = urls.compactMap { shareText($0) }
    guard let text = texts.first else { return }
    DispatchQueue.main.async { MiaoNative.shared.took(text) }
  }

  private func took(_ text: String) {
    if dartReady, let ch = channel {
      ch.invokeMethod("shared", arguments: text)
    } else {
      pendingShare = text
    }
  }

  /// miaozai://open?url=…：把 url= 后面的字拿出来。
  /// 没编码就塞进来的也认：里面的 & 是原来链接自己的，不能从那儿切断
  nonisolated static func shareText(_ u: URL) -> String? {
    guard u.scheme?.lowercased() == "miaozai",
      let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
      let at = q.range(of: "url=")
    else { return nil }
    let rest = String(q[at.upperBound...])
    let first = rest.components(separatedBy: "&").first ?? rest
    let coded = first.range(of: "%3A%2F%2F", options: .caseInsensitive) != nil
    let raw = coded || !first.contains("://") ? first : rest
    let s = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
    return s.isEmpty ? nil : String(s.prefix(4000))
  }

  // ---------------- 离开喵载后再下一会儿 ----------------

  private var svcOn = false
  private var task = UIBackgroundTaskIdentifier.invalid

  @objc private func back() {
    if svcOn { beginTask() }
  }

  /// 系统只肯多给半分钟左右。到点必须自己说结束，不然会被强行关掉
  private func beginTask() {
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "miao.download") {
      MainActor.assumeIsolated { MiaoNative.shared.endTask() }
    }
  }

  private func endTask() {
    guard task != .invalid else { return }
    let t = task
    task = .invalid
    UIApplication.shared.endBackgroundTask(t)
  }
}

// 这台 iPhone 的情况：型号、开机时间、能硬解什么、现在的网要不要流量钱、剪贴板像不像链接
import CoreMedia
import Foundation
import Network
import UIKit
import VideoToolbox

enum MiaoDevice {
  /// 比如 iPhone15,2
  static func model() -> String {
    if let s = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !s.isEmpty {
      return s
    }
    var u = utsname()
    uname(&u)
    return withUnsafeBytes(of: &u.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
  }

  /// 开机那一刻（毫秒）。这个钟睡着了也走，和安卓的 elapsedRealtime 一样
  static func bootAt() -> Int {
    let up = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6
    return Int(Date().timeIntervalSince1970 * 1000 - up)
  }

  private static let av1: CMVideoCodecType = 0x6176_3031  // 'av01'

  /// 系统播放器：H.264、HEVC 都能放；AV1 没有软解，芯片不支持就放不了
  static func codecs() -> [String: Bool] {
    let a = VTIsHardwareDecodeSupported(av1)
    return [
      "avc": true,
      "hevc": true,
      "av1": a,
      "avcHw": VTIsHardwareDecodeSupported(kCMVideoCodecType_H264),
      "hevcHw": VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),
      "av1Hw": a,
    ]
  }

  static func canDecode(_ codec: String, hdr: Bool) -> Bool {
    switch codec {
    case "av1": return VTIsHardwareDecodeSupported(av1)
    case "hevc": return true
    default: return !hdr
    }
  }
}

final class MiaoNet: @unchecked Sendable {
  static let shared = MiaoNet()
  private let monitor = NWPathMonitor()
  private let lock = NSLock()
  private var on = false

  func start() {
    lock.lock()
    defer { lock.unlock() }
    if on { return }
    on = true
    monitor.start(queue: DispatchQueue(label: "miao.net"))
  }

  /// 手机流量、别人的热点，或者开着「低数据模式」
  func metered() -> Bool {
    let p = monitor.currentPath
    return p.status == .satisfied && (p.isExpensive || p.isConstrained)
  }
}

enum MiaoClip {
  /// 剪贴板里像不像有链接。只问「像不像」，不拿内容，所以不会弹「允许粘贴」
  static func hint(_ r: Reply) {
    let url = \UIPasteboard.DetectedValues.probableWebURL  // 整段就是一个链接
    let link = \UIPasteboard.DetectedValues.links  // 字里面夹着链接（B站 复制出来的常这样）
    let want: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [url, link]
    UIPasteboard.general.detectPatterns(for: want) { res in
      switch res {
      case .success(let got): r.send(!got.isEmpty)
      case .failure: r.send(false)
      }
    }
  }
}

// 下载完成、专注到点这些通知。喵载开着时也弹个横幅，点一下直接打开那个文件
import UIKit
import UserNotifications

@MainActor
final class MiaoNotify: NSObject, UNUserNotificationCenterDelegate {
  static let shared = MiaoNotify()

  func start() {
    UNUserNotificationCenter.current().delegate = self
  }

  func post(_ title: String, _ text: String, _ path: String) {
    let c = UNMutableNotificationContent()
    c.title = title
    c.body = text
    c.sound = .default
    if !path.isEmpty { c.userInfo = ["path": path] }
    let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
    let front = UIApplication.shared.applicationState == .active
    MiaoNotify.send(req, mayAsk: front)
  }

  nonisolated private static func send(_ req: UNNotificationRequest, mayAsk: Bool) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { s in
      switch s.authorizationStatus {
      case .denied:
        break  // 用户不要通知：不提醒，不影响下载
      case .notDetermined:
        guard mayAsk else { return }
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
          if ok { center.add(req, withCompletionHandler: nil) }
        }
      default:
        center.add(req, withCompletionHandler: nil)
      }
    }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let path = response.notification.request.content.userInfo["path"] as? String ?? ""
    if !path.isEmpty {
      DispatchQueue.main.async { MiaoNotify.shared.openSoon(path) }
    }
    completionHandler()
  }

  /// 点通知时喵载可能刚开始启动，界面还没出来：最多等 10 秒
  private func openSoon(_ path: String) {
    Task { @MainActor in
      for _ in 0..<20 {
        if UIApplication.shared.applicationState == .active, MiaoTop.controller() != nil {
          _ = MiaoPreview.open(path)
          return
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
      }
    }
  }
}

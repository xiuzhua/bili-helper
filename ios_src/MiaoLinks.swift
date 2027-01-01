// 打开别的 App、系统设置页，还有从 B站 自己的登录页里拿登录信息（对应安卓的 BiliLogin.kt 和 openLink）
import UIKit
import WebKit

@MainActor
enum MiaoLinks {
  /// 回空串 = 打开了
  static func settings(_ done: @escaping @Sendable (String) -> Void) {
    guard let u = URL(string: UIApplication.openSettingsURLString) else {
      return done("打不开系统设置，请自己到 设置 → 喵载")
    }
    UIApplication.shared.open(u, options: [:]) { ok in
      done(ok ? "" : "打不开系统设置，请自己到 设置 → 喵载")
    }
  }

  /// 只开 B站 和喵载仓库的链接，和安卓放行的一样
  static func open(_ url: String, _ r: Reply) {
    guard let c = URLComponents(string: url), let u = c.url else {
      return r.send("只能打开 B站 和喵载仓库的链接")
    }
    let scheme = c.scheme ?? ""
    let host = c.host ?? ""
    let repo = "/xiuzhua/bili-helper"
    let web = scheme == "https" && c.user == nil && c.password == nil
    let ok =
      scheme == "bilibili"
      || (web && (host == "bilibili.com" || host.hasSuffix(".bilibili.com") || host == "b23.tv"))
      || (web && host == "github.com" && (c.path == repo || c.path.hasPrefix(repo + "/")))
    guard ok else { return r.send("只能打开 B站 和喵载仓库的链接") }
    UIApplication.shared.open(u, options: [:]) { done in
      if done { return r.send("") }
      r.send(scheme == "bilibili" ? "没装 B站 App" : "手机上没有能打开链接的应用")
    }
  }

  /// 把扫码登录的确认页交给 B站 App。
  /// 安卓能写明交给哪个 App，iPhone 做不到，所以只认 B站 自己给的确认页，别的一律不跳
  static func confirm(_ url: String, _ r: Reply) {
    guard let c = URLComponents(string: url), c.scheme == "https", c.user == nil, c.password == nil,
      c.host == "account.bilibili.com" || c.host == "passport.bilibili.com"
    else { return r.send(false) }
    let keep = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
    guard let q = url.addingPercentEncoding(withAllowedCharacters: keep),
      let link = URL(string: "bilibili://browser?url=" + q),
      UIApplication.shared.canOpenURL(link)
    else { return r.send(false) }
    UIApplication.shared.open(link, options: [:]) { ok in r.send(ok) }
  }

  // ---------------- B站 自己的登录页 ----------------

  nonisolated private static let names = [
    "SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid",
  ]

  /// 这条 Cookie 是不是发给 www.bilibili.com 的
  nonisolated private static func ours(_ c: HTTPCookie) -> Bool {
    var d = c.domain.lowercased()
    if d.hasPrefix(".") { d.removeFirst() }
    return names.contains(c.name) && (d == "bilibili.com" || d == "www.bilibili.com")
  }

  /// 只挑登录那几样，别的 Cookie 不往外给。拼成「名字=值; 名字=值」
  static func webLogin(_ r: Reply) {
    WKWebsiteDataStore.default().httpCookieStore.getAllCookies { all in
      let mine = all.filter { ours($0) }
      let parts = names.compactMap { n -> String? in
        guard let c = mine.first(where: { $0.name == n && !$0.value.isEmpty }) else { return nil }
        return "\(n)=\(c.value)"
      }
      r.send(parts.joined(separator: "; "))
    }
    late(r, "")
  }

  static func webLogout(_ r: Reply) {
    let store = WKWebsiteDataStore.default().httpCookieStore
    store.getAllCookies { all in
      let wait = DispatchGroup()
      for c in all where names.contains(c.name) && c.domain.lowercased().hasSuffix("bilibili.com") {
        wait.enter()
        store.delete(c) { wait.leave() }
      }
      wait.notify(queue: .main) { r.send(nil) }
    }
    late(r, nil)
  }

  /// 网页控件偶尔不回话，别让登录页一直转圈
  private static func late(_ r: Reply, _ v: String?) {
    DispatchQueue.global().asyncAfter(deadline: .now() + 6) { r.send(v) }
  }
}

// patch.py 会用这个文件换掉 flutter create 生成的 SceneDelegate.swift
// 别的 App（比如「快捷指令」）用 miaozai://open?url=… 把链接交过来，从这里进
import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    MiaoNative.arrived(connectionOptions.urlContexts.map { $0.url })
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    MiaoNative.arrived(URLContexts.map { $0.url })
  }
}

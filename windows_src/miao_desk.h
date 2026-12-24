// 喵载电脑版自己加的原生部分，由 windows_src/patch.py 放进 flutter create 生成的工程里。
//  - 只开一个：第二次双击图标，把已经开着的窗口叫出来（两个一起写存档会互相盖掉）
//  - 把链接、文件拖进窗口
//  - 托盘弹提醒（下载完了），点一下把窗口叫出来
//  - 键盘播放键和系统的播放卡片（在 miao_media.cpp，编不过时可以单独去掉）
// 都走一条叫 miao/desk 的通道和 Dart 说话，Dart 那头在 lib/desk_shell.dart
#ifndef MIAO_DESK_H_
#define MIAO_DESK_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

class MiaoDrop;
class MiaoMedia;

class MiaoDesk {
 public:
  // 程序一启动就叫。返回 false = 已经有一个在开着（并且叫出来了），这一个应该直接退出
  static bool ClaimSingle();
  // 开机自动启动时带 --tray：先不露面，待在托盘里
  static bool StartHidden();

  MiaoDesk(flutter::BinaryMessenger* messenger, HWND top, HWND view);
  ~MiaoDesk();

  // 窗口消息先给这里看一眼；有返回值就不用再往下传
  std::optional<LRESULT> Handle(HWND hwnd, UINT message, WPARAM wparam,
                                LPARAM lparam);

  void Tell(const char* method, flutter::EncodableValue args);

 private:
  bool Notify(const std::string& title, const std::string& text);

  HWND top_;
  HWND view_;
  bool ole_ = false;
  bool saved_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  MiaoDrop* drop_ = nullptr;
  std::unique_ptr<MiaoMedia> media_;
};

// 宽字符和 UTF-8 互转
std::string MiaoUtf8(const std::wstring& w);
std::wstring MiaoWide(const std::string& s);

// 系统按下播放键时发给窗口的消息，wparam 是哪个键
constexpr UINT kMiaoMediaMessage = WM_APP + 0x3A1;

#endif  // MIAO_DESK_H_

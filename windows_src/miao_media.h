// 键盘上的播放 / 暂停 / 上一首 / 下一首，还有按音量键时系统弹出来的播放卡片（SMTC）
#ifndef MIAO_MEDIA_H_
#define MIAO_MEDIA_H_

#include <windows.h>

#include <memory>
#include <string>

class MiaoMedia {
 public:
  struct State {
    std::wstring title, artist, cover;
    bool playing = false, next = false, prev = false;
  };
  MiaoMedia();
  ~MiaoMedia();
  // 第一次叫的时候才去接系统。返回 false = 这台电脑接不上（不影响放歌）
  bool Update(HWND hwnd, const State& state);
  // 不放了，把卡片收走
  void Off();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // MIAO_MEDIA_H_

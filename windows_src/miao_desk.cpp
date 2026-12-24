#include "miao_desk.h"

#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>

#include <vector>

#include "miao_media.h"
#include "resource.h"

namespace {

constexpr wchar_t kMutexName[] = L"Local\\com.xiuzhu.miaozai.single";
constexpr wchar_t kWindowProp[] = L"MiaoZaiMainWindow";
constexpr ULONG_PTR kCopyDataId = 0x4D49414F;  // MIAO
constexpr ULONG_PTR kQuitId = 0x4D494151;      // MIAQ
constexpr size_t kMaxText = 64 * 1024;

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

BOOL CALLBACK FindMain(HWND hwnd, LPARAM out) {
  if (::GetPropW(hwnd, kWindowProp) != nullptr) {
    *reinterpret_cast<HWND*>(out) = hwnd;
    return FALSE;
  }
  return TRUE;
}

// 命令行里除了程序自己和 -- 开头的开关，剩下的（拖到图标上的文件）用换行连起来
std::wstring CommandLineItems() {
  std::wstring out;
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return out;
  }
  for (int i = 1; i < argc; i++) {
    std::wstring a = argv[i];
    if (a.empty() || a.rfind(L"--", 0) == 0) {
      continue;
    }
    if (!out.empty()) {
      out += L"\n";
    }
    out += a;
  }
  ::LocalFree(argv);
  if (out.size() > kMaxText) {
    out.resize(kMaxText);
  }
  return out;
}

// 上次关掉时是铺满的，这次开机自动启动先待在托盘里：第一次露面时铺满
bool g_max_later = false;

void ShowUp(HWND hwnd) {
  if (g_max_later) {
    g_max_later = false;
    ::ShowWindow(hwnd, SW_SHOWMAXIMIZED);
  } else if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
}

// 叫醒已经开着的那个；它卡死了没反应就返回 false
bool WakeOther(HWND hwnd, ULONG_PTR id = kCopyDataId) {
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  ::AllowSetForegroundWindow(pid);
  std::wstring items = CommandLineItems();
  COPYDATASTRUCT data = {};
  data.dwData = id;
  data.cbData = static_cast<DWORD>((items.size() + 1) * sizeof(wchar_t));
  data.lpData = const_cast<wchar_t*>(items.c_str());
  DWORD_PTR result = 0;
  return ::SendMessageTimeoutW(hwnd, WM_COPYDATA, 0,
                               reinterpret_cast<LPARAM>(&data),
                               SMTO_ABORTIFHUNG, 5000, &result) != 0;
}

}  // namespace

std::string MiaoUtf8(const std::wstring& w) {
  if (w.empty()) {
    return std::string();
  }
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, w.data(),
                                      static_cast<int>(w.size()), nullptr, 0,
                                      nullptr, nullptr);
  std::string s(static_cast<size_t>(n), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                        &s[0], n, nullptr, nullptr);
  return s;
}

std::wstring MiaoWide(const std::string& s) {
  if (s.empty()) {
    return std::wstring();
  }
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                      static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(static_cast<size_t>(n), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        &w[0], n);
  return w;
}

bool MiaoDesk::StartHidden() {
  return ::wcsstr(::GetCommandLineW(), L"--tray") != nullptr;
}

bool MiaoDesk::ClaimSingle() {
  // 句柄故意不关：进程活着就一直占着，进程没了系统自己收走
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kMutexName);
  if (mutex == nullptr) {
    return true;  // 连锁都建不出来就别拦着了，能打开最要紧
  }
  // 安装、卸载前叫的：让开着的那个存好再退出，自己什么都不打开
  if (::wcsstr(::GetCommandLineW(), L"--quit") != nullptr) {
    HWND other = nullptr;
    ::EnumWindows(FindMain, reinterpret_cast<LPARAM>(&other));
    if (other != nullptr) {
      WakeOther(other, kQuitId);
    }
    return false;
  }
  const ULONGLONG begin = ::GetTickCount64();
  while (true) {
    const DWORD got = ::WaitForSingleObject(mutex, 200);
    // WAIT_ABANDONED：前一个刚退出或者闪退了，轮到自己
    if (got == WAIT_OBJECT_0 || got == WAIT_ABANDONED || got == WAIT_FAILED) {
      return true;
    }
    HWND other = nullptr;
    ::EnumWindows(FindMain, reinterpret_cast<LPARAM>(&other));
    if (other != nullptr && WakeOther(other)) {
      return false;
    }
    // 前一个还在启动（窗口没建好）或者正在退出，等一会儿
    if (::GetTickCount64() - begin > 12000) {
      break;
    }
  }
  if (!StartHidden()) {
    // 喵载已经开着，但是卡住了没反应。请打开任务管理器，结束「喵载」，再打开一次。
    ::MessageBoxW(nullptr,
                  L"\u55b5\u8f7d\u5df2\u7ecf\u5f00\u7740\uff0c\u4f46\u662f"
                  L"\u5361\u4f4f\u4e86\u6ca1\u53cd\u5e94\u3002\n\n"
                  L"\u8bf7\u6253\u5f00\u4efb\u52a1\u7ba1\u7406\u5668\uff0c"
                  L"\u7ed3\u675f\u300c\u55b5\u8f7d\u300d\uff0c\u518d\u6253"
                  L"\u5f00\u4e00\u6b21\u3002",
                  L"\u55b5\u8f7d", MB_OK | MB_ICONWARNING);
  }
  return false;
}

// ---------------- 拖进来 ----------------

class MiaoDrop : public IDropTarget {
 public:
  explicit MiaoDrop(MiaoDesk* desk) : desk_(desk) {
    url_format_ = static_cast<CLIPFORMAT>(
        ::RegisterClipboardFormatW(L"UniformResourceLocatorW"));
  }
  virtual ~MiaoDrop() = default;

  // 窗口先没了，系统手里可能还拿着这个对象
  void Detach() { desk_ = nullptr; }

  IFACEMETHODIMP QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) {
      return E_POINTER;
    }
    if (iid == IID_IUnknown || iid == IID_IDropTarget) {
      *out = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  IFACEMETHODIMP_(ULONG) AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&refs_));
  }
  IFACEMETHODIMP_(ULONG) Release() override {
    const LONG n = ::InterlockedDecrement(&refs_);
    if (n == 0) {
      delete this;
    }
    return static_cast<ULONG>(n);
  }

  IFACEMETHODIMP DragEnter(IDataObject* data, DWORD, POINTL,
                           DWORD* effect) override {
    const bool files = Has(data, CF_HDROP);
    ok_ = files || Has(data, url_format_) || Has(data, CF_UNICODETEXT);
    if (ok_ && desk_ != nullptr) {
      desk_->Tell("dragEnter",
                  EncodableValue(std::string(files ? "files" : "text")));
    }
    Choose(effect);
    return S_OK;
  }
  IFACEMETHODIMP DragOver(DWORD, POINTL, DWORD* effect) override {
    Choose(effect);
    return S_OK;
  }
  IFACEMETHODIMP DragLeave() override {
    Leave();
    return S_OK;
  }
  IFACEMETHODIMP Drop(IDataObject* data, DWORD, POINTL,
                      DWORD* effect) override {
    Choose(effect);
    Leave();
    if (!ok_ || desk_ == nullptr) {
      return S_OK;
    }
    EncodableMap out;
    EncodableList files = Files(data);
    if (!files.empty()) {
      out[EncodableValue("files")] = EncodableValue(files);
    } else {
      std::wstring text = Text(data, url_format_);
      if (text.empty()) {
        text = Text(data, CF_UNICODETEXT);
      }
      out[EncodableValue("text")] = EncodableValue(MiaoUtf8(text));
    }
    desk_->Tell("open", EncodableValue(out));
    return S_OK;
  }

 private:
  static FORMATETC Format(CLIPFORMAT f) {
    FORMATETC e = {};
    e.cfFormat = f;
    e.dwAspect = DVASPECT_CONTENT;
    e.lindex = -1;
    e.tymed = TYMED_HGLOBAL;
    return e;
  }
  static bool Has(IDataObject* data, CLIPFORMAT f) {
    FORMATETC e = Format(f);
    return data != nullptr && data->QueryGetData(&e) == S_OK;
  }
  void Choose(DWORD* effect) const {
    if (effect == nullptr) {
      return;
    }
    const DWORD can = *effect;
    *effect = !ok_                       ? DROPEFFECT_NONE
              : (can & DROPEFFECT_COPY) ? DROPEFFECT_COPY
              : (can & DROPEFFECT_LINK) ? DROPEFFECT_LINK
                                        : DROPEFFECT_NONE;
  }
  void Leave() {
    if (desk_ != nullptr) {
      desk_->Tell("dragLeave", EncodableValue());
    }
  }
  static std::wstring Text(IDataObject* data, CLIPFORMAT f) {
    std::wstring out;
    FORMATETC e = Format(f);
    STGMEDIUM m = {};
    if (data == nullptr || data->GetData(&e, &m) != S_OK) {
      return out;
    }
    if (m.hGlobal != nullptr) {
      const size_t max = ::GlobalSize(m.hGlobal) / sizeof(wchar_t);
      const wchar_t* p = static_cast<const wchar_t*>(::GlobalLock(m.hGlobal));
      if (p != nullptr) {
        for (size_t i = 0; i < max && i < kMaxText && p[i] != L'\0'; i++) {
          out += p[i];
        }
        ::GlobalUnlock(m.hGlobal);
      }
    }
    ::ReleaseStgMedium(&m);
    return out;
  }
  static EncodableList Files(IDataObject* data) {
    EncodableList out;
    FORMATETC e = Format(CF_HDROP);
    STGMEDIUM m = {};
    if (data == nullptr || data->GetData(&e, &m) != S_OK) {
      return out;
    }
    HDROP drop = static_cast<HDROP>(m.hGlobal);
    const UINT n = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < n && i < 200; i++) {
      const UINT len = ::DragQueryFileW(drop, i, nullptr, 0);
      std::wstring path(static_cast<size_t>(len) + 1, L'\0');
      ::DragQueryFileW(drop, i, &path[0], len + 1);
      path.resize(len);
      out.push_back(EncodableValue(MiaoUtf8(path)));
    }
    ::ReleaseStgMedium(&m);
    return out;
  }

  LONG refs_ = 1;
  MiaoDesk* desk_;
  CLIPFORMAT url_format_ = 0;
  bool ok_ = false;
};

// ---------------- 窗口 ----------------

MiaoDesk::MiaoDesk(flutter::BinaryMessenger* messenger, HWND top, HWND view)
    : top_(top), view_(view) {
  ::SetPropW(top_, kWindowProp, reinterpret_cast<HANDLE>(1));

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "miao/desk", &flutter::StandardMethodCodec::GetInstance());
  media_ = std::make_unique<MiaoMedia>();
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const EncodableMap* args = std::get_if<EncodableMap>(call.arguments());
        auto text = [args](const char* key) {
          if (args != nullptr) {
            auto it = args->find(EncodableValue(key));
            if (it != args->end()) {
              if (const auto* s = std::get_if<std::string>(&it->second)) {
                return *s;
              }
            }
          }
          return std::string();
        };
        auto flag = [args](const char* key) {
          if (args != nullptr) {
            auto it = args->find(EncodableValue(key));
            if (it != args->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) {
                return *b;
              }
            }
          }
          return false;
        };
        const std::string& name = call.method_name();
        if (name == "notify") {
          result->Success(EncodableValue(Notify(text("title"), text("text"))));
        } else if (name == "show") {
          // 从托盘里叫出来，或者照上次的样子第一次露面（max：铺满着露面，一步到位才不闪）
          if (flag("max")) {
            g_max_later = true;
          }
          ShowUp(top_);
          result->Success(EncodableValue(true));
        } else if (name == "saved") {
          saved_ = true;
          result->Success(EncodableValue(true));
        } else if (name == "maxLater") {
          g_max_later = true;
          result->Success(EncodableValue(true));
        } else if (name == "media") {
          MiaoMedia::State s;
          s.title = MiaoWide(text("title"));
          s.artist = MiaoWide(text("artist"));
          s.cover = MiaoWide(text("cover"));
          s.playing = flag("playing");
          s.next = flag("next");
          s.prev = flag("prev");
          result->Success(EncodableValue(media_->Update(top_, s)));
        } else if (name == "mediaOff") {
          media_->Off();
          result->Success(EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });

  // 拖放要 OLE。注册在画面那个子窗口上：鼠标底下是它
  ole_ = SUCCEEDED(::OleInitialize(nullptr));
  if (ole_) {
    drop_ = new MiaoDrop(this);
    if (FAILED(::RegisterDragDrop(view_, drop_))) {
      drop_->Release();
      drop_ = nullptr;
    }
  }
}

MiaoDesk::~MiaoDesk() {
  media_.reset();
  if (drop_ != nullptr) {
    drop_->Detach();
    ::RevokeDragDrop(view_);
    drop_->Release();
  }
  if (ole_) {
    ::OleUninitialize();
  }
  channel_->SetMethodCallHandler(nullptr);
  ::RemovePropW(top_, kWindowProp);
}

void MiaoDesk::Tell(const char* method, EncodableValue args) {
  channel_->InvokeMethod(method,
                         std::make_unique<EncodableValue>(std::move(args)));
}

// 借托盘图标弹一条系统提醒。图标是 tray_manager 放的（同一个窗口、编号 1），没有图标就弹不了
bool MiaoDesk::Notify(const std::string& title, const std::string& text) {
  NOTIFYICONDATAW n = {};
  n.cbSize = sizeof(n);
  n.hWnd = top_;
  n.uID = 1;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  n.hBalloonIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXICON), ::GetSystemMetrics(SM_CYICON),
      LR_DEFAULTCOLOR));
  ::lstrcpynW(n.szInfoTitle, MiaoWide(title).c_str(), ARRAYSIZE(n.szInfoTitle));
  ::lstrcpynW(n.szInfo, MiaoWide(text).c_str(), ARRAYSIZE(n.szInfo));
  const bool ok = ::Shell_NotifyIconW(NIM_MODIFY, &n) != FALSE;
  if (n.hBalloonIcon != nullptr) {
    ::DestroyIcon(n.hBalloonIcon);
  }
  return ok;
}

std::optional<LRESULT> MiaoDesk::Handle(HWND hwnd, UINT message, WPARAM wparam,
                                        LPARAM lparam) {
  switch (message) {
    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data != nullptr && data->dwData == kQuitId) {
        Tell("quit", EncodableValue());
        return TRUE;
      }
      if (data == nullptr || data->dwData != kCopyDataId) {
        return std::nullopt;
      }
      ShowUp(hwnd);
      const size_t n = data->cbData / sizeof(wchar_t);
      std::wstring text(static_cast<const wchar_t*>(data->lpData),
                        n > 0 ? n - 1 : 0);
      if (!text.empty()) {
        EncodableMap out;
        out[EncodableValue("args")] = EncodableValue(MiaoUtf8(text));
        Tell("open", EncodableValue(out));
      }
      return TRUE;
    }
    case WM_ENDSESSION: {
      // 关机、注销：这个消息一处理完程序就没了。先让 Dart 把下载进度存好、记下「是正常关的」，
      // 不然下次开机会问「上次是不是闪退了」。最多等两秒，别拖着人关机
      if (wparam == FALSE) {
        return std::nullopt;
      }
      saved_ = false;
      Tell("endSession", EncodableValue());
      const ULONGLONG begin = ::GetTickCount64();
      while (!saved_ && ::GetTickCount64() - begin < 2000) {
        MSG msg;
        while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
          ::TranslateMessage(&msg);
          ::DispatchMessageW(&msg);
        }
        ::Sleep(5);
      }
      return 0;
    }
    case WM_USER + 1:  // tray_manager 的托盘消息；点了提醒才归这里管
      if (LOWORD(lparam) == NIN_BALLOONUSERCLICK) {
        ShowUp(hwnd);
        Tell("notifyTap", EncodableValue());
        return 0;
      }
      return std::nullopt;
    case kMiaoMediaMessage:
      Tell("mediaKey", EncodableValue(static_cast<int32_t>(wparam)));
      return 0;
    default:
      return std::nullopt;
  }
}

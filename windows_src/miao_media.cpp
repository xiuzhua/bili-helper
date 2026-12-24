#include "miao_media.h"

#ifdef MIAO_NO_MEDIA

struct MiaoMedia::Impl {};
MiaoMedia::MiaoMedia() = default;
MiaoMedia::~MiaoMedia() = default;
bool MiaoMedia::Update(HWND, const State&) { return false; }
void MiaoMedia::Off() {}

#else

#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <windows.storage.streams.h>
#include <winstring.h>

#include "miao_desk.h"

namespace {

namespace wf = ABI::Windows::Foundation;
namespace wm = ABI::Windows::Media;
namespace ws = ABI::Windows::Storage::Streams;

// 用完自己放手的 COM 指针
template <typename T>
class Ref {
 public:
  Ref() = default;
  Ref(const Ref&) = delete;
  Ref& operator=(const Ref&) = delete;
  ~Ref() { reset(); }
  void reset() {
    if (p_ != nullptr) {
      p_->Release();
      p_ = nullptr;
    }
  }
  T** put() {
    reset();
    return &p_;
  }
  void** put_void() { return reinterpret_cast<void**>(put()); }
  T* get() const { return p_; }
  T* operator->() const { return p_; }
  explicit operator bool() const { return p_ != nullptr; }

 private:
  T* p_ = nullptr;
};

class HStr {
 public:
  explicit HStr(const std::wstring& s) {
    ::WindowsCreateString(s.c_str(), static_cast<UINT32>(s.size()), &h_);
  }
  HStr(const HStr&) = delete;
  HStr& operator=(const HStr&) = delete;
  ~HStr() { ::WindowsDeleteString(h_); }
  HSTRING get() const { return h_; }

 private:
  HSTRING h_ = nullptr;
};

using ButtonHandler = wf::ITypedEventHandler<
    wm::SystemMediaTransportControls*,
    wm::SystemMediaTransportControlsButtonPressedEventArgs*>;

// 系统在别的线程上通知按键，转手发给窗口，回到主线程再处理
class OnButton : public ButtonHandler {
 public:
  explicit OnButton(HWND hwnd) : hwnd_(hwnd) {}
  virtual ~OnButton() = default;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) {
      return E_POINTER;
    }
    if (iid == __uuidof(IUnknown) || iid == __uuidof(ButtonHandler) ||
        iid == __uuidof(IAgileObject)) {
      *out = static_cast<ButtonHandler*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&refs_));
  }
  ULONG STDMETHODCALLTYPE Release() override {
    const LONG n = ::InterlockedDecrement(&refs_);
    if (n == 0) {
      delete this;
    }
    return static_cast<ULONG>(n);
  }
  HRESULT STDMETHODCALLTYPE Invoke(
      wm::ISystemMediaTransportControls*,
      wm::ISystemMediaTransportControlsButtonPressedEventArgs* args) override {
    wm::SystemMediaTransportControlsButton button = {};
    if (args != nullptr && SUCCEEDED(args->get_Button(&button))) {
      ::PostMessageW(hwnd_, kMiaoMediaMessage, static_cast<WPARAM>(button), 0);
    }
    return S_OK;
  }

 private:
  LONG refs_ = 1;
  HWND hwnd_;
};

}  // namespace

struct MiaoMedia::Impl {
  Ref<wm::ISystemMediaTransportControls> smtc;
  EventRegistrationToken token = {};
  bool tried = false;
  State last;
  bool shown = false;

  bool Connect(HWND hwnd) {
    if (tried) {
      return static_cast<bool>(smtc);
    }
    tried = true;
    Ref<ISystemMediaTransportControlsInterop> interop;
    HStr name(L"Windows.Media.SystemMediaTransportControls");
    if (FAILED(::RoGetActivationFactory(
            name.get(), __uuidof(ISystemMediaTransportControlsInterop),
            interop.put_void())) ||
        !interop) {
      return false;
    }
    if (FAILED(interop->GetForWindow(
            hwnd, __uuidof(wm::ISystemMediaTransportControls),
            smtc.put_void())) ||
        !smtc) {
      smtc.reset();
      return false;
    }
    smtc->put_IsPlayEnabled(TRUE);
    smtc->put_IsPauseEnabled(TRUE);
    smtc->put_IsStopEnabled(TRUE);
    OnButton* handler = new OnButton(hwnd);
    smtc->add_ButtonPressed(handler, &token);
    handler->Release();
    return true;
  }

  // 封面只认网上的地址，系统自己去下
  static void Cover(wm::ISystemMediaTransportControlsDisplayUpdater* updater,
                    const std::wstring& url) {
    if (url.rfind(L"https://", 0) != 0) {
      updater->put_Thumbnail(nullptr);
      return;
    }
    Ref<wf::IUriRuntimeClassFactory> uris;
    Ref<ws::IRandomAccessStreamReferenceStatics> streams;
    HStr uri_name(L"Windows.Foundation.Uri");
    HStr stream_name(L"Windows.Storage.Streams.RandomAccessStreamReference");
    if (FAILED(::RoGetActivationFactory(uri_name.get(),
                                        __uuidof(wf::IUriRuntimeClassFactory),
                                        uris.put_void())) ||
        FAILED(::RoGetActivationFactory(
            stream_name.get(),
            __uuidof(ws::IRandomAccessStreamReferenceStatics),
            streams.put_void()))) {
      return;
    }
    HStr text(url);
    Ref<wf::IUriRuntimeClass> uri;
    Ref<ws::IRandomAccessStreamReference> ref;
    if (SUCCEEDED(uris->CreateUri(text.get(), uri.put())) && uri &&
        SUCCEEDED(streams->CreateFromUri(uri.get(), ref.put())) && ref) {
      updater->put_Thumbnail(ref.get());
    }
  }
};

MiaoMedia::MiaoMedia() : impl_(std::make_unique<Impl>()) {}

MiaoMedia::~MiaoMedia() {
  Off();
  if (impl_->smtc) {
    impl_->smtc->remove_ButtonPressed(impl_->token);
  }
}

bool MiaoMedia::Update(HWND hwnd, const State& s) {
  if (!impl_->Connect(hwnd)) {
    return false;
  }
  auto& smtc = impl_->smtc;
  smtc->put_IsEnabled(TRUE);
  smtc->put_IsNextEnabled(s.next ? TRUE : FALSE);
  smtc->put_IsPreviousEnabled(s.prev ? TRUE : FALSE);
  // 3 正在放，4 暂停
  smtc->put_PlaybackStatus(
      static_cast<wm::MediaPlaybackStatus>(s.playing ? 3 : 4));
  const State& old = impl_->last;
  if (!impl_->shown || old.title != s.title || old.artist != s.artist ||
      old.cover != s.cover) {
    Ref<wm::ISystemMediaTransportControlsDisplayUpdater> updater;
    if (SUCCEEDED(smtc->get_DisplayUpdater(updater.put())) && updater) {
      updater->put_Type(static_cast<wm::MediaPlaybackType>(1));  // 音乐
      Ref<wm::IMusicDisplayProperties> music;
      if (SUCCEEDED(updater->get_MusicProperties(music.put())) && music) {
        HStr title(s.title);
        HStr artist(s.artist);
        music->put_Title(title.get());
        music->put_Artist(artist.get());
      }
      Impl::Cover(updater.get(), s.cover);
      updater->Update();
    }
  }
  impl_->last = s;
  impl_->shown = true;
  return true;
}

void MiaoMedia::Off() {
  if (!impl_->smtc || !impl_->shown) {
    return;
  }
  impl_->shown = false;
  impl_->smtc->put_PlaybackStatus(static_cast<wm::MediaPlaybackStatus>(0));
  impl_->smtc->put_IsEnabled(FALSE);
}

#endif  // MIAO_NO_MEDIA

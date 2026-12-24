# CI 在 `flutter create --platforms=windows` 之后运行：把电脑版自己的东西接进生成的 Windows 工程
#  1. 图标、窗口标题、任务管理器里显示的名字
#  2. 关掉 Impeller：一部分显卡上掉帧、花屏；没有独立显卡驱动的电脑、远程桌面上干脆打不开
#  3. miao_desk / miao_media：只开一个、拖进来、弹提醒、播放键（见 miao_desk.h）
# 加 --no-media：不带播放键那块。只有整个编不过时才用，保证安装包总能出来
import pathlib
import shutil
import sys

# GitHub 的 Windows 机器默认不是 UTF-8，直接打印中文会报错停下
sys.stdout.reconfigure(encoding='utf-8', errors='replace')

here = pathlib.Path(__file__).resolve().parent
run = pathlib.Path('windows/runner')
media = '--no-media' not in sys.argv


def edit(name, *pairs):
    """每次都从 flutter create 生成的原样改起，重复跑也没事"""
    p, orig = run / name, run / (name + '.orig')
    if not orig.exists():
        shutil.copy(p, orig)
    s = orig.read_text(encoding='utf-8')
    for old, new in pairs:
        if old not in s:
            raise SystemExit(f'{name} 里找不到：{old}')
        s = s.replace(old, new, 1)
    p.write_text(s, encoding='utf-8', newline='\n')
    print('改好', name)


shutil.copy(here.parent / 'branding/windows/app_icon.ico', run / 'resources/app_icon.ico')
for f in ['miao_desk.h', 'miao_desk.cpp', 'miao_media.h', 'miao_media.cpp']:
    shutil.copy(here / f, run / f)

edit(
    'main.cpp',
    ('#include "flutter_window.h"\n', '#include "flutter_window.h"\n#include "miao_desk.h"\n'),
    # 一定要最先判断：第二个连引擎都不用启动，更碰不到存档
    (
        '  // Attach to console when present',
        '  if (!MiaoDesk::ClaimSingle()) {\n    return EXIT_SUCCESS;\n  }\n\n'
        '  // Attach to console when present',
    ),
    (
        '  flutter::DartProject project(L"data");\n',
        '  flutter::DartProject project(L"data");\n'
        '  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);\n',
    ),
    ('L"bili_helper"', 'L"\\u55b5\\u8f7d"'),
)
edit(
    'flutter_window.h',
    ('#include "win32_window.h"\n', '#include "miao_desk.h"\n#include "win32_window.h"\n'),
    (
        '  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;\n',
        '  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;\n\n'
        '  std::unique_ptr<MiaoDesk> miao_;\n',
    ),
)
edit(
    'flutter_window.cpp',
    (
        '  SetChildContent(flutter_controller_->view()->GetNativeWindow());\n',
        '  SetChildContent(flutter_controller_->view()->GetNativeWindow());\n'
        '  miao_ = std::make_unique<MiaoDesk>(\n'
        '      flutter_controller_->engine()->messenger(), GetHandle(),\n'
        '      flutter_controller_->view()->GetNativeWindow());\n',
    ),
    (
        '    this->Show();\n',
        # Dart 已经按上次的样子摆好、铺满了就别再动它；这里只是万一 Dart 没露面时的保底
        '    if (!MiaoDesk::StartHidden() && !::IsWindowVisible(GetHandle())) {\n'
        '      this->Show();\n    }\n',
    ),
    ('  if (flutter_controller_) {\n    flutter_controller_ = nullptr;', '  miao_ = nullptr;\n  if (flutter_controller_) {\n    flutter_controller_ = nullptr;'),
    (
        '  // Give Flutter, including plugins',
        '  if (miao_) {\n'
        '    std::optional<LRESULT> done = miao_->Handle(hwnd, message, wparam, lparam);\n'
        '    if (done) {\n      return *done;\n    }\n  }\n\n'
        '  // Give Flutter, including plugins',
    ),
)
edit(
    'CMakeLists.txt',
    ('  "main.cpp"\n', '  "main.cpp"\n  "miao_desk.cpp"\n  "miao_media.cpp"\n'),
    (
        'target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")\n',
        'target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")\n'
        'target_link_libraries(${BINARY_NAME} PRIVATE "ole32.lib" "shell32.lib" "advapi32.lib")\n'
        + (
            'target_link_libraries(${BINARY_NAME} PRIVATE "runtimeobject.lib")\n'
            if media
            else 'target_compile_definitions(${BINARY_NAME} PRIVATE "MIAO_NO_MEDIA")\n'
        )
        # 源码里有中文注释。不说明是 UTF-8 的话，微软的编译器按英文系统的编码读会报警告，警告又当成错误
        + 'target_compile_options(${BINARY_NAME} PRIVATE "/utf-8")\n'
        # 自己加的两个文件：有警告也接着编
        + 'set_source_files_properties("miao_desk.cpp" "miao_media.cpp" PROPERTIES COMPILE_OPTIONS "/WX-")\n',
    ),
)
# 隔空手势认手只用处理器算：显卡那几个大文件（四十多兆）不下载、不打包
edit(
    '../CMakeLists.txt',
    (
        'include(flutter/generated_plugins.cmake)\n',
        'set(FLUTTER_LITERT_BUNDLE_DESKTOP_RUNTIME OFF)\ninclude(flutter/generated_plugins.cmake)\n',
    ),
)
# 任务管理器里显示「喵载」。只能改 FileDescription：ProductName 和 CompanyName 是存档文件夹的名字，
# 改了就找不到以前的数据
edit('Runner.rc', ('VALUE "FileDescription", "bili_helper"', 'VALUE "FileDescription", "喵载"'))
print('播放键：', '带' if media else '不带')

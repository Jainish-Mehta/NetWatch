#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")

namespace {

std::wstring GetExeDir() {
  wchar_t exe_path[MAX_PATH] = {};
  DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (len == 0) return L".";
  std::wstring full(exe_path, len);
  size_t pos = full.find_last_of(L"\\/");
  return (pos == std::wstring::npos) ? L"." : full.substr(0, pos);
}

bool FileExists(const std::wstring& path) {
  DWORD attr = ::GetFileAttributesW(path.c_str());
  return (attr != INVALID_FILE_ATTRIBUTES) && !(attr & FILE_ATTRIBUTE_DIRECTORY);
}

bool IsRunningAsAdmin() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elevation = {};
  DWORD size = sizeof(elevation);
  BOOL ok = ::GetTokenInformation(token, TokenElevation, &elevation, size, &size);
  ::CloseHandle(token);
  return ok && elevation.TokenIsElevated != 0;
}

bool RelaunchAsAdmin() {
  wchar_t exe_path[MAX_PATH] = {};
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return false;
  }
  HINSTANCE res = ::ShellExecuteW(nullptr, L"runas", exe_path, nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(res) > 32;
}

void StopStaleMitmdump() {
  std::wstring cmd = L"taskkill.exe /F /IM mitmdump.exe";
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi = {};
  if (::CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    ::WaitForSingleObject(pi.hProcess, 2000);
    ::CloseHandle(pi.hProcess);
    ::CloseHandle(pi.hThread);
  }
}

class CaptureBackend {
 public:
  CaptureBackend() = default;
  ~CaptureBackend() { Stop(); }

  void Start() {
    StopStaleMitmdump();

    std::wstring exe_dir = GetExeDir();
    std::wstring bundled_mitm = exe_dir + L"\\backend\\mitmdump.exe";
    std::wstring mitm_exe = FileExists(bundled_mitm) ? bundled_mitm : L"mitmdump.exe";

    std::wstring addon_path = exe_dir + L"\\capture\\netwatch_addon.py";
    if (!FileExists(addon_path)) {
      addon_path = L"C:\\dev\\net_watch\\capture\\netwatch_addon.py";
    }

    std::wstring log_dir = exe_dir + L"\\logs";
    ::CreateDirectoryW(log_dir.c_str(), nullptr);
    std::wstring log_path = log_dir + L"\\backend_engine.log";

    job_ = ::CreateJobObjectW(nullptr, nullptr);
    if (job_ != nullptr) {
      JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli = {};
      jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      ::SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
    }

    SECURITY_ATTRIBUTES sa = {};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    log_file_ = ::CreateFileW(
        log_path.c_str(),
        GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        &sa,
        CREATE_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr);

    STARTUPINFOW si = {};
    si.cb = sizeof(si);
    BOOL inherit = FALSE;
    if (log_file_ != INVALID_HANDLE_VALUE) {
      si.dwFlags = STARTF_USESTDHANDLES;
      si.hStdOutput = log_file_;
      si.hStdError = log_file_;
      si.hStdInput = ::GetStdHandle(STD_INPUT_HANDLE);
      inherit = TRUE;
    }

    std::wstring cmd =
        L"\"" + mitm_exe + L"\" -q -s \"" + addon_path + L"\" --mode local";

    if (::CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, inherit,
                         CREATE_NO_WINDOW, nullptr, exe_dir.c_str(), &si, &pi_)) {
      started_ = true;
      if (job_ != nullptr) {
        ::AssignProcessToJobObject(job_, pi_.hProcess);
      }
    }
  }

  void Stop() {
    if (started_) {
      ::TerminateProcess(pi_.hProcess, 0);
      ::WaitForSingleObject(pi_.hProcess, 1500);
      ::CloseHandle(pi_.hProcess);
      ::CloseHandle(pi_.hThread);
      started_ = false;
    }
    if (job_ != nullptr) {
      ::CloseHandle(job_);
      job_ = nullptr;
    }
    if (log_file_ != INVALID_HANDLE_VALUE) {
      ::CloseHandle(log_file_);
      log_file_ = INVALID_HANDLE_VALUE;
    }
  }

 private:
  HANDLE job_ = nullptr;
  HANDLE log_file_ = INVALID_HANDLE_VALUE;
  PROCESS_INFORMATION pi_ = {};
  bool started_ = false;
};

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

#ifdef NDEBUG
  if (!IsRunningAsAdmin()) {
    if (RelaunchAsAdmin()) {
      return EXIT_SUCCESS;
    }
  }
#endif

  CaptureBackend backend;
#ifdef NDEBUG
  if (IsRunningAsAdmin()) {
    backend.Start();
  }
#endif

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"NetWatch", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  backend.Stop();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
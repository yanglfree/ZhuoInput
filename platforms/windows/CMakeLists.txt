cmake_minimum_required(VERSION 3.20)
project(ZhuoInputWindows LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(MSVC)
    add_compile_options(/utf-8)
endif()

if(WIN32)
    # Match Rust RUSTFLAGS="-C target-feature=+crt-static" to eliminate VCRUNTIME140.dll dependency
    cmake_policy(SET CMP0091 NEW)
    set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")
endif()

option(ZHUO_WIN_BUILD_HOST_TESTS "Build portable Windows core/broker host tests on non-Windows hosts" OFF)
option(ZHUO_BUILD_TIP "Build COM TSF Text Input Processor DLL (zhuo_tip)" ON)
option(ZHUO_BUILD_BROKER "Build out-of-process ZhuoBroker.exe and Windows test runner" ON)

set(ZHUO_WIN_ARCH "x64" CACHE STRING "Target Windows architecture (x64, x86, arm64)")
set(ZHUO_APP_VERSION "0.2.1" CACHE STRING "ZhuoInput Windows application SemVer")
set(ZHUO_FFI_LIB "" CACHE FILEPATH "Path to zhuo_ffi static library (.lib on Windows or .a on macOS/Linux)")

set(ZHUO_WIN_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/include")
set(ZHUO_FFI_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../crates/zhuo-ffi/include")

set(ZHUO_CORE_SOURCES
    src/core/ZhuoGuids.cpp
    src/core/ZhuoIpcCodec.cpp
    src/core/ZhuoKeyTranslator.cpp
    src/core/ZhuoWinConfig.cpp
    src/core/ZhuoCandidateLayout.cpp
    src/core/ZhuoScreenshotCore.cpp
    src/core/ZhuoUpdateCore.cpp
)

add_library(zhuo_win_core STATIC ${ZHUO_CORE_SOURCES})
target_compile_definitions(zhuo_win_core PUBLIC "ZHUO_APP_VERSION_STR=\"${ZHUO_APP_VERSION}\"")
target_include_directories(zhuo_win_core PUBLIC
    "${ZHUO_WIN_INCLUDE_DIR}"
    "${ZHUO_FFI_INCLUDE_DIR}"
)

if(ZHUO_WIN_BUILD_HOST_TESTS)
    if(NOT ZHUO_FFI_LIB)
        message(FATAL_ERROR "ZHUO_FFI_LIB must be set when ZHUO_WIN_BUILD_HOST_TESTS=ON")
    endif()
    add_executable(zhuo_win_host_tests
        src/core/ZhuoBrokerSessionManager.cpp
        tests/HostCoreAndBrokerTests.cpp
    )
    target_link_libraries(zhuo_win_host_tests PRIVATE zhuo_win_core "${ZHUO_FFI_LIB}")
    if(APPLE)
        target_link_libraries(zhuo_win_host_tests PRIVATE
            "-framework Security"
            "-framework CoreFoundation"
            iconv
            pthread
            dl
            m
        )
    elseif(UNIX)
        target_link_libraries(zhuo_win_host_tests PRIVATE pthread dl m)
    endif()
endif()

if(WIN32)
    if(ZHUO_WIN_ARCH STREQUAL "x64")
        set(ZHUO_TIP_OUTPUT_NAME "zhuo_tip64")
    elseif(ZHUO_WIN_ARCH STREQUAL "x86")
        set(ZHUO_TIP_OUTPUT_NAME "zhuo_tip32")
    elseif(ZHUO_WIN_ARCH STREQUAL "arm64")
        set(ZHUO_TIP_OUTPUT_NAME "zhuo_tip_arm64")
    else()
        set(ZHUO_TIP_OUTPUT_NAME "zhuo_tip")
    endif()

    if(ZHUO_BUILD_TIP)
        add_library(zhuo_tip SHARED
            src/tip/TipDllMain.cpp
            src/tip/TipRegister.cpp
            src/tip/TipBrokerClient.cpp
            src/tip/TipDisplayAttribute.cpp
            src/tip/TipLangBarButton.cpp
            src/tip/TipEditSession.cpp
            src/tip/ZhuoTextService.cpp
            src/tip/zhuo_tip.def
            resources/zhuo_tip.rc
        )
        set_target_properties(zhuo_tip PROPERTIES
            OUTPUT_NAME "${ZHUO_TIP_OUTPUT_NAME}"
            PREFIX ""
        )
        target_compile_definitions(zhuo_tip PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
        target_include_directories(zhuo_tip PRIVATE "${ZHUO_WIN_INCLUDE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/resources")
        target_link_libraries(zhuo_tip PRIVATE
            zhuo_win_core
            ole32
            oleaut32
            uuid
            advapi32
            user32
            shlwapi
        )
    endif()

    if(ZHUO_BUILD_BROKER)
        if(NOT ZHUO_FFI_LIB)
            message(FATAL_ERROR "ZHUO_FFI_LIB must be set when ZHUO_BUILD_BROKER=ON")
        endif()

        add_library(zhuo_broker_lib STATIC
            src/core/ZhuoBrokerSessionManager.cpp
            src/broker/BrokerPipeServer.cpp
            src/broker/CandidateWindow.cpp
            src/broker/StatusHudWindow.cpp
            src/broker/FloatingStatusBarWindow.cpp
            src/broker/TrayController.cpp
            src/broker/PreferencesWindow.cpp
            src/broker/ScreenshotOverlay.cpp
            src/broker/AutoUpdater.cpp
            src/broker/UpdateDialogWindow.cpp
        )
        target_compile_definitions(zhuo_broker_lib PUBLIC UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
        target_include_directories(zhuo_broker_lib PUBLIC
            "${ZHUO_WIN_INCLUDE_DIR}"
            "${ZHUO_FFI_INCLUDE_DIR}"
            "${CMAKE_CURRENT_SOURCE_DIR}/resources"
        )
        target_link_libraries(zhuo_broker_lib PUBLIC
            zhuo_win_core
            "${ZHUO_FFI_LIB}"
            synchronization
            ntdll
            bcrypt
            userenv
            winhttp
            ws2_32
            d2d1
            dwrite
            dwmapi
            windowscodecs
            ole32
            oleaut32
            uuid
            advapi32
            user32
            gdi32
            shell32
            shlwapi
            comctl32
            comdlg32
            uxtheme
        )

        add_executable(ZhuoBroker WIN32
            src/broker/BrokerMain.cpp
            resources/zhuo_broker.rc
        )
        target_link_libraries(ZhuoBroker PRIVATE zhuo_broker_lib)
        if(MSVC)
            if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
                target_link_options(ZhuoBroker PRIVATE "/ENTRY:wWinMainCRTStartup")
            else()
                target_link_options(ZhuoBroker PRIVATE "/ENTRY:wWinMainCRTStartup" "/MANIFEST:NO")
            endif()
        endif()

        add_executable(ZhuoWinTests
            tests/HostCoreAndBrokerTests.cpp
            tests/Win32PlatformTests.cpp
        )
        target_compile_definitions(ZhuoWinTests PRIVATE ZHUO_WIN32_PLATFORM_TESTS=1)
        target_link_libraries(ZhuoWinTests PRIVATE zhuo_broker_lib)
    endif()
endif()

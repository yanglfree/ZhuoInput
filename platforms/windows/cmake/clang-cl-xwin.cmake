set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_VERSION 10.0)
set(CMAKE_TRY_COMPILE_CONFIGURATION Release)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

if(NOT DEFINED ZHUO_WIN_ARCH)
    set(ZHUO_WIN_ARCH "x64")
endif()

if(NOT DEFINED ZHUO_XWIN_DIR)
    get_filename_component(_ZHUO_REPO_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)
    set(ZHUO_XWIN_DIR "${_ZHUO_REPO_ROOT}/build/xwin-sdk")
endif()

if(ZHUO_WIN_ARCH STREQUAL "x64")
    set(CMAKE_SYSTEM_PROCESSOR AMD64)
    set(_CLANG_TARGET "x86_64-pc-windows-msvc")
    set(_XWIN_ARCH "x86_64")
    set(_LLD_MACHINE "X64")
elseif(ZHUO_WIN_ARCH STREQUAL "x86")
    set(CMAKE_SYSTEM_PROCESSOR X86)
    set(_CLANG_TARGET "i686-pc-windows-msvc")
    set(_XWIN_ARCH "x86")
    set(_LLD_MACHINE "X86")
elseif(ZHUO_WIN_ARCH STREQUAL "arm64")
    set(CMAKE_SYSTEM_PROCESSOR ARM64)
    set(_CLANG_TARGET "aarch64-pc-windows-msvc")
    set(_XWIN_ARCH "aarch64")
    set(_LLD_MACHINE "ARM64")
else()
    message(FATAL_ERROR "Unsupported ZHUO_WIN_ARCH='${ZHUO_WIN_ARCH}' (expected x64, x86, or arm64)")
endif()

find_program(ZHUO_CLANG_CL clang-cl HINTS /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin REQUIRED)
find_program(ZHUO_LLD_LINK lld-link HINTS /opt/homebrew/opt/lld/bin /opt/homebrew/opt/llvm/bin /usr/local/opt/lld/bin REQUIRED)
find_program(ZHUO_LLVM_RC llvm-rc HINTS /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin REQUIRED)
find_program(ZHUO_LLVM_LIB llvm-lib HINTS /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin REQUIRED)

set(CMAKE_C_COMPILER "${ZHUO_CLANG_CL}")
set(CMAKE_CXX_COMPILER "${ZHUO_CLANG_CL}")
set(CMAKE_LINKER "${ZHUO_LLD_LINK}")
set(CMAKE_AR "${ZHUO_LLVM_LIB}")
set(CMAKE_RC_COMPILER "${ZHUO_LLVM_RC}")
set(CMAKE_MT "true")

set(_XWIN_INC_FLAGS
    "-imsvc \"${ZHUO_XWIN_DIR}/crt/include\" -imsvc \"${ZHUO_XWIN_DIR}/sdk/include/ucrt\" -imsvc \"${ZHUO_XWIN_DIR}/sdk/include/um\" -imsvc \"${ZHUO_XWIN_DIR}/sdk/include/shared\" -imsvc \"${ZHUO_XWIN_DIR}/sdk/include/winrt\""
)
set(_COMMON_CL_FLAGS "--target=${_CLANG_TARGET} -Wno-nonportable-include-path -Wno-pragma-pack -Wno-unused-command-line-argument -D_CRT_SECURE_NO_WARNINGS ${_XWIN_INC_FLAGS}")

set(CMAKE_C_FLAGS_INIT "${_COMMON_CL_FLAGS}")
set(CMAKE_CXX_FLAGS_INIT "${_COMMON_CL_FLAGS} /EHsc")

set(_LINK_LIBPATHS
    "/MACHINE:${_LLD_MACHINE} /LIBPATH:\"${ZHUO_XWIN_DIR}/crt/lib/${_XWIN_ARCH}\" /LIBPATH:\"${ZHUO_XWIN_DIR}/sdk/lib/ucrt/${_XWIN_ARCH}\" /LIBPATH:\"${ZHUO_XWIN_DIR}/sdk/lib/um/${_XWIN_ARCH}\""
)
set(CMAKE_EXE_LINKER_FLAGS_INIT "${_LINK_LIBPATHS}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "${_LINK_LIBPATHS}")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "${_LINK_LIBPATHS}")

set(CMAKE_RC_FLAGS_INIT "/I \"${ZHUO_XWIN_DIR}/sdk/include/um\" /I \"${ZHUO_XWIN_DIR}/sdk/include/shared\" /I \"${ZHUO_XWIN_DIR}/crt/include\"")

set(CMAKE_FIND_ROOT_PATH "${ZHUO_XWIN_DIR}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)

cmake_minimum_required(VERSION 3.24)
project(ZhuoInputWindows LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Thin in-process COM Text Input Processor DLL (buildable for x64, x86 WoW64, ARM64)
add_library(zhuo_tip SHARED
    src/ZhuoKeyTranslator.cpp
)

target_include_directories(zhuo_tip PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../../crates/zhuo-ffi/include
)

if (WIN32)
    target_link_libraries(zhuo_tip PRIVATE ole32 oleaut32 uuid advapi32 user32)
endif()

# Out-of-process Broker executable hosting libzhuo_ffi & Direct2D Candidate UI
add_executable(ZhuoBroker
    src/ZhuoKeyTranslator.cpp
)
target_compile_definitions(ZhuoBroker PRIVATE ZHUO_BROKER_ONLY=1)
target_include_directories(ZhuoBroker PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../../crates/zhuo-ffi/include
)

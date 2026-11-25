cmake_minimum_required(VERSION 3.16)
project(zhuo_napi LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(zhuo_napi SHARED zhuo_napi.cpp)

target_include_directories(zhuo_napi PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../crates/zhuo-ffi/include
)

# Link prebuilt libzhuo_ffi.a for aarch64-unknown-linux-ohos when cross-compiled via ohos-sdk
if (EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/libs/${OHOS_ARCH}/libzhuo_ffi.a")
    target_link_libraries(zhuo_napi PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/libs/${OHOS_ARCH}/libzhuo_ffi.a
        libace_napi.z.so
        libhilog_ndk.z.so
    )
else()
    target_link_libraries(zhuo_napi PRIVATE
        libace_napi.z.so
        libhilog_ndk.z.so
    )
endif()

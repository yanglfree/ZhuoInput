cmake_minimum_required(VERSION 3.18.1)
project(zhuo_jni)

add_library(zhuo_ffi SHARED IMPORTED)
set_target_properties(
    zhuo_ffi PROPERTIES
    IMPORTED_LOCATION "${CMAKE_CURRENT_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libzhuo_ffi.so"
)

add_library(zhuo_jni SHARED zhuo_jni.cpp)

target_include_directories(zhuo_jni PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

target_link_options(zhuo_jni PRIVATE "-Wl,-z,max-page-size=16384")

find_library(log-lib log)

target_link_libraries(zhuo_jni zhuo_ffi ${log-lib})

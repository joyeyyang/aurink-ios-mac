# Desktop build of the Aurink inference bridge (Android uses the NDK/Gradle
# externalNativeBuild wiring in the app module, Phase 3, with this same .cpp).
#
# Expects:
#   - whisper.cpp checked out / unpacked, built as a library
#     (WHISPER_ROOT points at the source tree; libwhisper must already be built
#     into WHISPER_ROOT/build/bin, or set WHISPER_LIB_DIR/WHISPER_INCLUDE_DIR).
#   - llama.cpp prebuilt release unpacked (LLAMA_ROOT: contains libllama.so /
#     llama.dll next to the binaries; the header comes from LLAMA_INCLUDE_DIR).
#   - a JDK (for jni.h) unless JNI_INCLUDE_DIR is given.

cmake_minimum_required(VERSION 3.16)
project(aurink_bridge CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT DEFINED JNI_INCLUDE_DIR)
    find_package(JNI REQUIRED)
    set(JNI_INCLUDE_DIRS ${JNI_INCLUDE_DIRS})
else()
    set(JNI_INCLUDE_DIRS ${JNI_INCLUDE_DIR} ${JNI_INCLUDE_DIR}/linux ${JNI_INCLUDE_DIR}/win32 ${JNI_INCLUDE_DIR}/darwin)
endif()

if(NOT DEFINED WHISPER_INCLUDE_DIR)
    set(WHISPER_INCLUDE_DIR ${WHISPER_ROOT}/include ${WHISPER_ROOT}/ggml/include)
endif()
if(NOT DEFINED WHISPER_LIB_DIR)
    set(WHISPER_LIB_DIR ${WHISPER_ROOT}/build/bin)
endif()
if(NOT DEFINED LLAMA_LIB_DIR)
    set(LLAMA_LIB_DIR ${LLAMA_ROOT})
endif()

add_library(aurink_bridge SHARED src/aurink_bridge.cpp)

target_include_directories(aurink_bridge PRIVATE
    ${JNI_INCLUDE_DIRS}
    ${WHISPER_INCLUDE_DIR}
    ${LLAMA_INCLUDE_DIR}
)

target_link_directories(aurink_bridge PRIVATE ${WHISPER_LIB_DIR} ${LLAMA_LIB_DIR})

target_link_libraries(aurink_bridge PRIVATE whisper llama)

# The loader resolves ggml/whisper/llama siblings at runtime; Kotlin sets
# java.library.path / LD_LIBRARY_PATH to the two lib dirs before System.load.

# Android NDK build of libaurink_bridge: the same shim the desktop JVM loads,
# plus whisper.cpp and llama.cpp built from source for each ABI.
#
# WHISPER_ROOT / LLAMA_ROOT point at source checkouts (set from
# androidApp/build.gradle.kts via the aurink.whisperRoot / aurink.llamaRoot
# properties). whisper.cpp and llama.cpp are both CMake projects; building
# them here keeps one .so per ABI with all of ggml inside.

cmake_minimum_required(VERSION 3.22.1)
project(aurink_bridge_android CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# --- whisper.cpp (library only) ---
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
add_subdirectory(${WHISPER_ROOT} whisper-build EXCLUDE_FROM_ALL)

# --- llama.cpp (library only) ---
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
add_subdirectory(${LLAMA_ROOT} llama-build EXCLUDE_FROM_ALL)

add_library(aurink_bridge SHARED ${CMAKE_CURRENT_SOURCE_DIR}/../../../../native/src/aurink_bridge.cpp)

target_include_directories(aurink_bridge PRIVATE
    ${WHISPER_ROOT}/include
    ${WHISPER_ROOT}/ggml/include
    ${LLAMA_ROOT}/include
)

target_link_libraries(aurink_bridge PRIVATE whisper llama log android)

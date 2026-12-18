set(NITRO_NATIVE "${CMAKE_CURRENT_SOURCE_DIR}/../src/native")

# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. You should not increase this
# version, as doing so will cause the plugin to fail to compile for some
# customers of the plugin.
cmake_minimum_required(VERSION 3.14)

# Project-level configuration.
set(PROJECT_NAME "nitro_media_picker")
project(${PROJECT_NAME} LANGUAGES CXX)

# Invoke the build for native code shared with the other target platforms.
# This can be changed to accommodate different builds.
set(NITRO_IMPL_SRC_nitro_media_picker "${CMAKE_CURRENT_SOURCE_DIR}/src/HybridNitroMediaPicker.cpp")
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../src" "${CMAKE_CURRENT_BINARY_DIR}/shared")

# List of absolute paths to libraries that should be bundled with the plugin.
# This list could contain prebuilt libraries, or libraries created by an
# external build triggered from this build file.
set(nitro_media_picker_bundled_libraries
  # Defined in ../src/CMakeLists.txt.
  # This can be changed to accommodate different builds.
  $<TARGET_FILE:nitro_media_picker>
  PARENT_SCOPE
)

# Native Windows APIs used by the media picker implementation: COM file
# dialog, WIC image decoding/encoding and Media Foundation video metadata.
target_link_libraries(nitro_media_picker PRIVATE
  ole32 oleaut32 shell32 windowscodecs propsys mfplat mfreadwrite mfuuid user32
)

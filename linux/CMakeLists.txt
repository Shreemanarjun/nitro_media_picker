set(NITRO_NATIVE "${CMAKE_CURRENT_SOURCE_DIR}/../src/native")

# The Flutter tooling requires that developers have CMake 3.10 or later
# installed. You should not increase this version, as doing so will cause
# the plugin to fail to compile for some customers of the plugin.
cmake_minimum_required(VERSION 3.10)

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

# GTK3 + GdkPixbuf are used by the Linux media picker backend (file chooser
# and image decode/scale/encode).
find_package(PkgConfig REQUIRED)
pkg_check_modules(NITRO_MMP_GTK REQUIRED gtk+-3.0)
pkg_check_modules(NITRO_MMP_GDK_PIXBUF REQUIRED gdk-pixbuf-2.0)
target_include_directories(nitro_media_picker PRIVATE
  ${NITRO_MMP_GTK_INCLUDE_DIRS}
  ${NITRO_MMP_GDK_PIXBUF_INCLUDE_DIRS}
)
target_compile_options(nitro_media_picker PRIVATE
  ${NITRO_MMP_GTK_CFLAGS_OTHER}
  ${NITRO_MMP_GDK_PIXBUF_CFLAGS_OTHER}
)
target_link_libraries(nitro_media_picker PRIVATE
  ${NITRO_MMP_GTK_LIBRARIES}
  ${NITRO_MMP_GDK_PIXBUF_LIBRARIES}
)

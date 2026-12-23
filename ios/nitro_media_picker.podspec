#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint nitro_media_picker.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'nitro_media_picker'
  s.version          = '1.0.1'
  s.summary          = 'High-performance all-platform media picker for Flutter.'
  s.description      = <<-DESC
Native system media picker and camera capture for Flutter over Nitro FFI,
with optional resizing, re-encoding, EXIF handling, video trimming and
thumbnails.
                       DESC
  s.homepage         = 'https://github.com/Shreemanarjun/nitro_media_picker'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Shreeman Arjun Sahu' => 'Shreemanarjunsahu@gmail.com' }

  # This will ensure the source files in Classes/ are included in the native
  # builds of apps using this FFI plugin. Podspec does not support relative
  # paths, so Classes contains a forwarder C file that relatively imports
  # `../src/*` so that the C sources can be shared among all target platforms.
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'CLANG_CXX_LIBRARY' => 'libc++',
    'HEADER_SEARCH_PATHS' => '$(inherited) "${PODS_TARGET_SRCROOT}/../src/native" "${PODS_TARGET_SRCROOT}/../src" "${PODS_TARGET_SRCROOT}/../lib/src/generated/cpp"'
  }
  s.swift_version = '5.9'
end

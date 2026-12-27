cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "desktop_bridge.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

# v2.0.0: X11 global hotkey (XGrabKey). Optional: when libx11 headers are not
# installed the runner still builds and Wayland users use `--toggle-dictation`.
find_package(PkgConfig QUIET)
if(PkgConfig_FOUND)
  pkg_check_modules(X11 QUIET IMPORTED_TARGET x11)
  if(X11_FOUND)
    target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::X11)
    target_compile_definitions(${BINARY_NAME} PRIVATE VOICEACCEPT_HAVE_X11)
  endif()
endif()

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

cmake_minimum_required(VERSION 3.22)
project(ibus-ogura VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(GNUInstallDirs)
find_package(PkgConfig REQUIRED)
pkg_check_modules(IBUS REQUIRED IMPORTED_TARGET ibus-1.0>=1.5.21)
find_package(nlohmann_json REQUIRED)

add_subdirectory(src)
add_subdirectory(po)

# Lapis++ test fixture: a CMake project whose dependency (fmt) comes from vcpkg in manifest mode.
cmake_minimum_required(VERSION 3.21)
project(lapis_vcpkg_fixture CXX)

find_package(fmt CONFIG REQUIRED)

add_executable(greet src/main.cpp)
target_compile_features(greet PRIVATE cxx_std_17)
target_link_libraries(greet PRIVATE fmt::fmt)

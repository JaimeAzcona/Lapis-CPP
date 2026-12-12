# Lapis++ test fixture: a CMake project with a library, an include folder and an executable.
# The IDE tests copy this folder; they never build in it.
cmake_minimum_required(VERSION 3.20)
project(LapisCMakeFixture LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(geometry STATIC src/geometry.cpp src/checksum.c)
target_include_directories(geometry PUBLIC include)

add_executable(shapes src/main.cpp)
target_link_libraries(shapes PRIVATE geometry)

cmake_minimum_required(VERSION 3.21)
project(flux-camera VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui Multimedia)

add_executable(flux-camera src/main.cpp)
target_link_libraries(flux-camera PRIVATE Qt6::Widgets Qt6::Gui Qt6::Multimedia)
install(TARGETS flux-camera RUNTIME DESTINATION bin)

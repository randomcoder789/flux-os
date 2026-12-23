cmake_minimum_required(VERSION 3.21)
project(flux-monitor VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)

add_executable(flux-monitor src/main.cpp)
target_link_libraries(flux-monitor PRIVATE Qt6::Widgets Qt6::Gui)
install(TARGETS flux-monitor RUNTIME DESTINATION bin)

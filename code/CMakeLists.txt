cmake_minimum_required(VERSION 3.21)
project(flux-code VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)

add_executable(flux-code src/main.cpp src/flux_theme.h)
target_link_libraries(flux-code PRIVATE Qt6::Widgets Qt6::Gui)
install(TARGETS flux-code RUNTIME DESTINATION bin)

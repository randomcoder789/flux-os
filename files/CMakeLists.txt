cmake_minimum_required(VERSION 3.21)
project(flux-files VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)

add_executable(flux-files
    src/main.cpp
    src/filewindow.cpp
    src/filewindow.h
)
target_link_libraries(flux-files PRIVATE Qt6::Widgets Qt6::Gui)
install(TARGETS flux-files RUNTIME DESTINATION bin)

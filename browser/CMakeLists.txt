cmake_minimum_required(VERSION 3.21)
project(flux-browser VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets WebEngineCore WebEngineWidgets)

add_executable(flux-browser
    src/main.cpp
    src/adblock.cpp
    src/adblock.h
    src/browserwindow.cpp
    src/browserwindow.h
    src/fluxwebpage.cpp
    src/fluxwebpage.h
)

target_link_libraries(flux-browser PRIVATE
    Qt6::Widgets
    Qt6::WebEngineCore
    Qt6::WebEngineWidgets
)

install(TARGETS flux-browser RUNTIME DESTINATION bin)

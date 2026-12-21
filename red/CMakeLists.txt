cmake_minimum_required(VERSION 3.21)
project(flux-red VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)
find_package(PkgConfig REQUIRED)
pkg_check_modules(SQLITE3 REQUIRED IMPORTED_TARGET sqlite3)

add_library(flux-red-core STATIC
    src/catalog.cpp src/catalog.h
    src/store.cpp src/store.h
    src/runner.cpp src/runner.h
)
target_include_directories(flux-red-core PUBLIC src)
target_link_libraries(flux-red-core PUBLIC Qt6::Core Qt6::Gui PkgConfig::SQLITE3)
if(UNIX AND NOT APPLE)
    target_link_libraries(flux-red-core PUBLIC util)
endif()

add_executable(flux-red
    src/main.cpp
    src/redwindow.cpp
    src/redwindow.h
)
target_link_libraries(flux-red PRIVATE flux-red-core Qt6::Widgets Qt6::Gui)

enable_testing()
add_executable(flux-red-tests tests/test_main.cpp)
target_link_libraries(flux-red-tests PRIVATE flux-red-core)
add_test(NAME flux-red-tests COMMAND flux-red-tests)

install(TARGETS flux-red RUNTIME DESTINATION bin)

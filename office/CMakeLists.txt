cmake_minimum_required(VERSION 3.21)
project(flux-office VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)
find_package(LibXml2 REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(LIBZIP REQUIRED IMPORTED_TARGET libzip)

add_library(flux-office-core STATIC
    src/ooxml/xml.cpp src/ooxml/package.cpp src/ooxml/compat.cpp
    src/formula/lexer.cpp src/formula/parser.cpp src/formula/functions.cpp src/formula/eval.cpp
    src/docx/model.cpp src/docx/reader.cpp src/docx/writer.cpp
    src/xlsx/model.cpp src/xlsx/reader.cpp src/xlsx/writer.cpp
    src/pptx/model.cpp src/pptx/reader.cpp src/pptx/writer.cpp
)
target_include_directories(flux-office-core PUBLIC src)
target_link_libraries(flux-office-core PUBLIC Qt6::Gui Qt6::Widgets LibXml2::LibXml2 PkgConfig::LIBZIP)

add_executable(flux-office
    src/main.cpp src/app.cpp
    src/ui/modebar.cpp src/ui/warningbar.cpp src/ui/docview.cpp
    src/ui/sheetview.cpp src/ui/slideview.cpp src/ui/slideshow.cpp
)
target_link_libraries(flux-office PRIVATE flux-office-core)

enable_testing()
add_executable(flux-office-tests tests/test_main.cpp)
target_link_libraries(flux-office-tests PRIVATE flux-office-core)
add_test(NAME flux-office-tests COMMAND flux-office-tests)

install(TARGETS flux-office RUNTIME DESTINATION bin)

add_executable(ibus-engine-ogura main.cpp engine.cpp settings.cpp "${PROJECT_SOURCE_DIR}/../common/connection.cpp")
target_include_directories(ibus-engine-ogura PRIVATE "${PROJECT_SOURCE_DIR}/../common")
target_compile_definitions(ibus-engine-ogura PRIVATE OGURA_SERVER="${CMAKE_INSTALL_FULL_LIBEXECDIR}/ogura/ogura-server" OGURA_VERSION="${PROJECT_VERSION}"
  GETTEXT_PACKAGE="ibus-ogura" OGURA_LOCALEDIR="${CMAKE_INSTALL_FULL_LOCALEDIR}")
target_compile_options(ibus-engine-ogura PRIVATE -Wall -Wextra)
target_link_libraries(ibus-engine-ogura PRIVATE PkgConfig::IBUS nlohmann_json::nlohmann_json)
install(TARGETS ibus-engine-ogura DESTINATION "${CMAKE_INSTALL_LIBEXECDIR}/ogura")

configure_file(ogura.xml.in ogura.xml @ONLY)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/ogura.xml" DESTINATION "${CMAKE_INSTALL_DATADIR}/ibus/component")

add_library(ogura MODULE engine.cpp "${PROJECT_SOURCE_DIR}/../common/connection.cpp")
target_include_directories(ogura PRIVATE "${PROJECT_SOURCE_DIR}/../common")
set_target_properties(ogura PROPERTIES PREFIX "lib" POSITION_INDEPENDENT_CODE ON CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(ogura PRIVATE OGURA_SERVER="${CMAKE_INSTALL_FULL_LIBEXECDIR}/ogura/ogura-server"
  FCITX_GETTEXT_DOMAIN="fcitx5-ogura" FCITX_INSTALL_LOCALEDIR="${CMAKE_INSTALL_FULL_LOCALEDIR}")
target_compile_options(ogura PRIVATE -Wall -Wextra)
target_link_libraries(ogura PRIVATE Fcitx5::Core Fcitx5::Config nlohmann_json::nlohmann_json)
install(TARGETS ogura DESTINATION "${FCITX_INSTALL_ADDONDIR}")

configure_file(ogura-addon.conf.in ogura-addon.conf @ONLY)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/ogura-addon.conf" RENAME ogura.conf DESTINATION "${FCITX_INSTALL_PKGDATADIR}/addon")
install(FILES ogura-inputmethod.conf RENAME ogura.conf DESTINATION "${FCITX_INSTALL_PKGDATADIR}/inputmethod")

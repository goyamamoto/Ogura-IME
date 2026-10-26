find_package(Fcitx5Module REQUIRED COMPONENTS TestFrontend)

# Types keys into fcitx5 itself with the addon loaded (no display), against a running ogura-server: what comes out is
# checked as the app would receive it
add_executable(testogura testogura.cpp)
target_compile_definitions(testogura PRIVATE
  OGURA_BUILD_DIR="${CMAKE_BINARY_DIR}" FCITX_ADDON_DIR="${FCITX_INSTALL_ADDONDIR}" FCITX_PKGDATA_DIR="${FCITX_INSTALL_PKGDATADIR}")
target_link_libraries(testogura PRIVATE Fcitx5::Core Fcitx5::Module::TestFrontend)
add_dependencies(testogura ogura)

# The addon's description next to its library, as an installed one has it
configure_file("${CMAKE_SOURCE_DIR}/src/ogura-inputmethod.conf" "${CMAKE_BINARY_DIR}/share/inputmethod/ogura.conf" COPYONLY)
add_custom_command(TARGET testogura POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_BINARY_DIR}/share/addon"
  COMMAND "${CMAKE_COMMAND}" -E copy "${CMAKE_BINARY_DIR}/src/ogura-addon.conf" "${CMAKE_BINARY_DIR}/share/addon/ogura.conf")
add_test(NAME testogura COMMAND testogura)

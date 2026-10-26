find_package(Gettext REQUIRED)
gettext_process_po_files(ja ALL PO_FILES ja.po)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/ja.gmo" RENAME fcitx5-ogura.mo DESTINATION "${CMAKE_INSTALL_LOCALEDIR}/ja/LC_MESSAGES")

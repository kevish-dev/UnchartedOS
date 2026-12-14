on run argv
    set installerVolume to POSIX file (item 1 of argv) as alias
    set backgroundImage to POSIX file ((item 1 of argv) & "/.background/Installer.png") as alias

    tell application "Finder"
        open installerVolume
        set installerWindow to container window of item installerVolume
        set current view of installerWindow to icon view
        set toolbar visible of installerWindow to false
        set statusbar visible of installerWindow to false
        set bounds of installerWindow to {230, 180, 790, 500}

        tell icon view options of installerWindow
            set arrangement to not arranged
            set icon size to 96
            set text size to 13
            set background picture to backgroundImage
        end tell

        tell item installerVolume
            set position of item "UnchartedOS.app" to {143, 140}
            set position of item "Applications" to {417, 140}
            set extension hidden of item "UnchartedOS.app" to true
        end tell

        close installerWindow
    end tell
end run

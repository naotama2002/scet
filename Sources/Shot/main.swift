import AppKit

// Dock に出さないメニューバーアプリとして起動する（Info.plist の LSUIElement も true）。
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()

import AppKit

let application = NSApplication.shared
let coordinator = AppCoordinator()
application.setActivationPolicy(.accessory)
application.delegate = coordinator
application.run()

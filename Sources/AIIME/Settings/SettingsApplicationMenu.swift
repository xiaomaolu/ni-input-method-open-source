import AppKit

@MainActor
enum SettingsApplicationMenu {
    private static let editMenuTitle = "编辑"

    static func installIfNeeded() {
        let mainMenu = NSApp.mainMenu ?? NSMenu(title: "")
        if mainMenu.items.isEmpty {
            let applicationItem = NSMenuItem()
            applicationItem.submenu = NSMenu(title: ProductBrand.displayName)
            mainMenu.addItem(applicationItem)
        }
        configureApplicationMenu(mainMenu.items[0].submenu)
        guard mainMenu.item(withTitle: editMenuTitle) == nil else {
            NSApp.mainMenu = mainMenu
            return
        }

        let editMenu = NSMenu(title: editMenuTitle)
        addItem("撤销", action: "undo:", key: "z", to: editMenu)
        addItem(
            "重做",
            action: "redo:",
            key: "z",
            modifiers: [.command, .shift],
            to: editMenu
        )
        editMenu.addItem(.separator())
        addItem("剪切", action: "cut:", key: "x", to: editMenu)
        addItem("复制", action: "copy:", key: "c", to: editMenu)
        addItem("粘贴", action: "paste:", key: "v", to: editMenu)
        addItem(
            "粘贴并匹配样式",
            action: "pasteAsPlainText:",
            key: "v",
            modifiers: [.command, .option, .shift],
            to: editMenu
        )
        editMenu.addItem(.separator())
        addItem("全选", action: "selectAll:", key: "a", to: editMenu)

        let editItem = NSMenuItem()
        editItem.title = editMenuTitle
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    static var isConfigured: Bool {
        guard
            let editMenu = NSApp.mainMenu?
                .item(withTitle: editMenuTitle)?
                .submenu
        else {
            return false
        }
        let requiredActions = [
            "undo:", "cut:", "copy:", "paste:", "selectAll:",
        ].map(NSSelectorFromString)
        let editMenuReady = requiredActions.allSatisfy { action in
            editMenu.items.contains { $0.action == action }
        }
        let updateAction = #selector(SoftwareUpdateController.checkForUpdates(_:))
        let updateMenuReady = NSApp.mainMenu?.items.first?.submenu?.items
            .contains { $0.action == updateAction } == true
        return editMenuReady && updateMenuReady
    }

    private static func configureApplicationMenu(_ menu: NSMenu?) {
        guard
            let menu,
            !menu.items.contains(where: {
                $0.action == #selector(
                    SoftwareUpdateController.checkForUpdates(_:)
                )
            })
        else {
            return
        }
        let updater = SoftwareUpdateController.shared
        let item = NSMenuItem(
            title: "检查更新…",
            action: #selector(SoftwareUpdateController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        item.target = updater
        menu.addItem(item)
    }

    private static func addItem(
        _ title: String,
        action: String,
        key: String,
        modifiers: NSEvent.ModifierFlags = .command,
        to menu: NSMenu
    ) {
        let item = NSMenuItem(
            title: title,
            action: NSSelectorFromString(action),
            keyEquivalent: key
        )
        item.keyEquivalentModifierMask = modifiers
        menu.addItem(item)
    }
}

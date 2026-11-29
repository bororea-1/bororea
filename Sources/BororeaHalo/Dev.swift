import Foundation

/// Developer builds (`./build.sh`) include test tools: launch flags like `--preview`,
/// `--log-halo`, `--test-pulse`, and `-debug…` switches. Public builds (`./build.sh --public`,
/// used by `make-installer.sh`) compile them out, so users can't trigger them by accident.
#if DEV_TOOLS
let devTools = true
#else
let devTools = false
#endif

/// A launch flag that only works in developer builds.
func devFlag(_ name: String) -> Bool { devTools && CommandLine.arguments.contains(name) }

/// A launch option with a value (e.g. `--test-pulse <file>`), developer builds only.
func devValue(_ name: String) -> String? {
    guard devTools, let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

/// A `-debug…` defaults switch, developer builds only.
func devSwitch(_ key: String) -> Bool { devTools && UserDefaults.standard.bool(forKey: key) }

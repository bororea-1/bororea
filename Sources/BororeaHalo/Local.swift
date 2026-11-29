import SwiftUI

/// `@State` is a compiler macro in this SDK and Command Line Tools ships without the
/// SwiftUI macro plugin. Aliasing the underlying property wrapper sidesteps the macro.
typealias Local = SwiftUICore.State

import SwiftUI

// In recent SDKs `@State` resolves to a macro whose plugin ships only with Xcode, so builds with just the
// Command Line Tools fail. The underlying property wrapper still exists; this alias uses it directly.
typealias ViewState<Value> = SwiftUI.State<Value>

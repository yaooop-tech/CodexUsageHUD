import SwiftUI

// Select the SwiftUI property wrapper explicitly. Some standalone macOS SDKs
// declare an identically named State macro without shipping its compiler plug-in.
typealias HUDState<Value> = SwiftUI.State<Value>

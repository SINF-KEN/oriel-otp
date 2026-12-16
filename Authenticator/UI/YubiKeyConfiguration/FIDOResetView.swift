/*
 * Copyright (C) 2022 Yubico.
 * Copyright (C) 2026 Kenzi Voyer.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import SwiftUI

fileprivate let resetMessageText = String(
    localized:
        "Your credentials, as well as any PIN set, will be removed from this YubiKey. Make sure to first disable these from their respective web sites to avoid being locked out of your accounts."
)

struct FIDOResetView: View {

    var completion: (() -> Void)
    @Environment(\.dismiss) private var dismiss
    @State var model = FIDOResetViewModel()

    @State var presentConfirmAlert = false
    @State var presentErrorAlert = false
    @State var progress = 0.0
    @State var messageText = resetMessageText
    @State var enableResetButton = true
    @State var errorMessage: String? = nil
    @State var keyHasBeenReset = false
    @State var image = Image(systemName: "exclamationmark.triangle")
    @State var imageColor = Color(.systemRed)

    var body: some View {
        SettingsView(image: image, imageColor: imageColor) {
            Text("Reset FIDO application").scaledFont(.title2).bold().opacity(keyHasBeenReset ? 0.2 : 1.0)
                .accessibilityAddTraits(.isHeader)
            ProgressView(value: progress, total: 1.0).opacity(keyHasBeenReset ? 0.2 : 1.0)
            Text(messageText).scaledFont(.subheadline).multilineTextAlignment(.center).opacity(keyHasBeenReset ? 0.2 : 1.0)
        } buttons: {
            SettingsButton(String(localized: "Reset FIDO")) {
                presentConfirmAlert.toggle()
            }
            .disabled(!enableResetButton)
        }
        .navigationTitle(Text("Reset FIDO"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "Warning!", isPresented: $presentConfirmAlert, presenting: model,
            actions: { model in
                Button(role: .destructive) {
                    presentConfirmAlert.toggle()
                    model.reset()
                } label: {
                    Text("Reset")
                }
                Button(role: .cancel) {
                    presentConfirmAlert.toggle()
                } label: {
                    Text("Cancel")
                }
            },
            message: { _ in
                Text("This will irrevocably delete all U2F and FIDO2 accounts, including passkeys, from your YubiKey.")
            }
        )
        .alert(
            errorMessage ?? String(localized: "Unknown error"), isPresented: $presentErrorAlert,
            actions: {
                Button(role: .cancel) {
                    errorMessage = nil
                    if model.state.isError() {
                        dismiss()
                    }
                } label: {
                    Text("OK")
                }
            }
        )
        .onChange(of: model.state) { _, _ in
            updateState()
        }
        .onAppear() {
            updateState()
        }
        .onDisappear {
            model.cancelReset()
            completion()
        }
    }

    func updateState() {
        withAnimation(.unlessReduceMotion) {
            switch model.state {
            case .ready:
                self.enableResetButton = true
                self.messageText = resetMessageText
            case .removeKey:
                self.progress = 0.25
                self.enableResetButton = false
                self.messageText = String(localized: "Unplug your YubiKey.", comment: "FIDO reset view")
            case .insertKey:
                self.progress = 0.5
                self.messageText = String(localized: "Plug your YubiKey back in.", comment: "FIDO reset view")
            case .touchKey:
                self.progress = 0.75
                self.messageText = String(localized: "Touch your YubiKey to confirm the reset.", comment: "FIDO reset view")
            case .success:
                self.progress = 1.0
                self.keyHasBeenReset = true
                self.enableResetButton = false
                self.messageText = String(
                    localized: "The FIDO application of your YubiKey has been reset to factory defaults.", comment: "FIDO reset view")
                self.image = Image(systemName: "checkmark.circle")
                self.imageColor = Color(.systemGreen)
            case .error(let error):
                self.enableResetButton = true
                self.presentErrorAlert = true
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

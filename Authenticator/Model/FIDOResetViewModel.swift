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

import Foundation
import OSLog
import Observation
import YubiKit

@Observable class FIDOResetViewModel {

    var state: ResetState = .ready

    enum ResetState: Equatable {
        case ready, success, error(Error)
        // Over USB the YubiKey only accepts a reset just after it's plugged in, and then waits for a touch.
        case removeKey, insertKey, touchKey

        static func == (lhs: FIDOResetViewModel.ResetState, rhs: FIDOResetViewModel.ResetState) -> Bool {
            switch (lhs, rhs) {
            case (.ready, .ready):
                return true
            case (.removeKey, .removeKey), (.insertKey, .insertKey), (.touchKey, .touchKey):
                return true
            case (.success, .success):
                return true
            case (.error(_), .error(_)):
                return true
            default:
                return false
            }
        }

        func isError() -> Bool {
            switch self {
            case (.error(_)):
                return true
            default:
                return false
            }
        }
    }

    @ObservationIgnored private var resetTask: Task<Void, Never>?

    func reset() {
        resetTask = Task {
            do {
                let connection = try await ConnectionManager.shared.anyConnection()
                switch connection {
                case is USBSmartCardConnection:
                    #if os(macOS)
                        let key = try await YubiKey(connection: connection)
                        await resetUSB(deviceInfo: key.deviceInfo)
                    #else
                        state = .error(FidoViewModelError.usbNotSupported)
                    #endif
                #if os(iOS)
                    case let connection as NFCSmartCardConnection:
                        await resetNFC(connection: connection)
                #endif
                default:
                    state = .error(String(localized: "Unknown error"))
                }
            } catch  where error.isNFCCancelledByUser || error is CancellationError {
                // The user dismissed the NFC sheet or cancelled the reset.
            } catch {
                state = .error(LocalizedErrorWrapper(error: error))
            }
        }
    }

    func cancelReset() {
        resetTask?.cancel()
    }

    init() {
        Logger.allocation.debug("FIDOresetViewModel: init")
    }

    deinit {
        Logger.allocation.debug("FIDOresetViewModel: deinit")
    }
}

#if os(iOS)
    extension FIDOResetViewModel {
        private func resetNFC(connection: NFCSmartCardConnection) async {
            do {
                let session = try await connection.fido2Session()
                try await session.reset().value
                let message = String(localized: "Reset FIDO application", comment: "FIDO reset NFC confirmation message")
                ConnectionManager.shared.closeNFC(message: message)
                state = .success
            } catch {
                let localizedError = LocalizedErrorWrapper(error: error)
                ConnectionManager.shared.closeNFC(errorMessage: localizedError.localizedDescription)
                state = .error(localizedError)
            }
        }
    }
#endif

#if os(macOS)
    extension FIDOResetViewModel {
        // A key with a hidden serial number can only be tracked by its USB port.
        nonisolated static func matchesResetKey(serial: UInt, reinsertedSerial: UInt, samePort: Bool) -> Bool {
            serial == reinsertedSerial && (serial != 0 || samePort)
        }

        private func resetUSB(deviceInfo: DeviceInfo) async {
            do {
                let current = try await ConnectionManager.shared.fidoConnection(matching: deviceInfo)
                let locationID = current.device.locationID
                await current.close(error: nil)
                state = .removeKey
                try await ConnectionManager.shared.waitForFIDORemoval(locationID: locationID)
                let otherLocationIDs = try await ConnectionManager.shared.fidoLocationIDs()
                state = .insertKey
                let connection = try await ConnectionManager.shared.waitForFIDOInsertion(excluding: otherLocationIDs)
                do {
                    let key = try await YubiKey(connection: connection)
                    guard
                        Self.matchesResetKey(
                            serial: deviceInfo.serialNumber, reinsertedSerial: key.deviceInfo.serialNumber,
                            samePort: connection.device.locationID == locationID)
                    else {
                        throw FidoViewModelError.differentKey
                    }
                    let session = try await CTAP2.Session.makeSession(connection: connection)
                    try Task.checkCancellation()
                    for try await status in await session.reset() {
                        switch status {
                        case .waitingForUser:
                            state = .touchKey
                        case .finished:
                            await connection.close(error: nil)
                            state = .success
                            return
                        default:
                            break
                        }
                    }
                    try Task.checkCancellation()
                    throw FidoViewModelError.resetIncomplete
                } catch {
                    await connection.close(error: nil)
                    throw error
                }
            } catch is CancellationError {
                // The user left the reset view.
            } catch {
                state = .error(LocalizedErrorWrapper(error: error))
            }
        }
    }
#endif

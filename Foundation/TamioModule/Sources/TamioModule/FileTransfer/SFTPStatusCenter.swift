//
//  SFTPStatusCenter.swift
//  TamioModule
//
//  Tracks which saved servers currently have at least one active SFTP
//  connection across file browser panes and transfer contexts so Home and
//  Servers views can reflect live SFTP connectivity even when background
//  shell metrics are unavailable.
//

import Combine
import Foundation

@MainActor
public final class SFTPStatusCenter: ObservableObject {
    public static let shared = SFTPStatusCenter()

    /// Machine IDs that currently have at least one connected SFTP session.
    @Published public private(set) var connectedMachineIDs: Set<RDMachine.ID> = []

    /// Maps each session owner token to its machine ID so multiple panes open
    /// to the same host keep it marked connected until the last one closes.
    private var owners: [UUID: RDMachine.ID] = [:]

    private init() {}

    public func isConnected(_ machineID: RDMachine.ID) -> Bool {
        connectedMachineIDs.contains(machineID)
    }

    public func setConnected(_ connected: Bool, owner: UUID, machine: RDMachine.ID) {
        if connected {
            guard owners[owner] != machine else { return }
            owners[owner] = machine
        } else {
            guard owners.removeValue(forKey: owner) != nil else { return }
        }
        publishIfChanged()
    }

    public func unregister(owner: UUID) {
        guard owners.removeValue(forKey: owner) != nil else { return }
        publishIfChanged()
    }

    public nonisolated static func unregisterFromDeinit(owner: UUID) {
        Task { @MainActor in
            SFTPStatusCenter.shared.unregister(owner: owner)
        }
    }

    private func publishIfChanged() {
        let next = Set(owners.values)
        if next != connectedMachineIDs {
            connectedMachineIDs = next
        }
    }
}

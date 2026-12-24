# iSurface P2P investigation

Status: lab prototype, not deployed to the working iPad receiver or installed Mac app.

## Verified on macOS 14.8.10

`tools/p2p_probe.swift` compiled with Command Line Tools and ran a listener and browser using `NWParameters.includePeerToPeer = true` for `_isurface-p2p-probe._tcp`.

Observed result:

```text
listener state=ready
browser state=ready
result endpoint=iSurface-P2P-Probe-7726._isurface-p2p-probe._tcp.local. interfaces=[awdl0[type=wifi],en0[type=wifi],lo0[type=loopback]]
client state=ready
client path: wifi=true interfaces=[awdl0[type=wifi]]
listener received 4 bytes: ping
```

This proves that the available SDK enables peer-to-peer browsing and that Network.framework selects `awdl0` for the connection. A same-machine loopback does not measure AWDL radio throughput or cross-device latency.

The installed macOS SDK header documents the flag as: allow advertising, resolving and connecting over peer-to-peer interfaces when listening or establishing outbound connections; default false; available since macOS 10.14 / iOS 12.

## Prototype changes

- `Shared/StreamReceiver.startListener`: enable `includePeerToPeer` on the TCP listener. The same Bonjour service remains visible on infrastructure Wi-Fi and AWDL.
- `Mac/OpenSidecarMacApp.startBrowsing`: browse with a P2P-enabled TCP parameter set.
- `Mac/MacSender.connectTCP`: allow the Bonjour dial to select the P2P path.
- `Mac/MacSender.openCursorChannel`: allow the cursor UDP side channel to follow the AWDL path. The receiver UDP listener already enabled P2P upstream.
- `project.yml`: build a side-by-side receiver as `com.prom1se.isurface.receiver`, display name `iSurface P2P`.
- `tools/build_p2p_receiver.sh`: unsigned IPA build for a Mac with Xcode and XcodeGen.

The Mac lab sender compiles successfully. The iPad target has not been built because this Mac only has Command Line Tools and no `iphoneos` SDK or Xcode.

## Required prototype test

1. Build the side-by-side receiver IPA and install it with TrollStore, leaving the existing OpenDisplay receiver untouched.
2. Connect once on the same LAN to prove the P2P-enabled listener is backward compatible.
3. Turn off the Mac and iPad Wi-Fi network association while keeping both Wi-Fi and Bluetooth radios enabled. Keep both devices awake and the new receiver in the foreground.
4. Connect from the lab Mac sender. The sender connection-path log must contain only `awdl0` rather than `en0`.
5. Measure sustained animation plus pointer motion: capFps, receiver fps, cur, enc50, e2e50/e2e95, stalls/hitches, and Mb/s. Acceptance target is 119–120fps with stable tail latency before replacing the working receiver.

## Risks to evaluate

- TCP retransmission head-of-line blocking may be visible over AWDL. If so, evaluate real-time UDP/QUIC datagrams with pacing and FEC before changing the fallback.
- AWDL shares the radio with infrastructure Wi-Fi and Bluetooth. A P2P-only transport mode may need an explicit UI setting to avoid disturbing battery life or LAN behavior.
- Current OpenDisplay transport is unencrypted and has no app-layer pairing. Outdoor P2P will need authentication/encryption before being treated as safe on untrusted radio environments.
- AWDL range and quality at desks, bags and outdoors require hardware measurements on the target M1 MacBook Air and iPad Pro.

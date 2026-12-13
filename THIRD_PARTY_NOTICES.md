# Third-party notices

Shengmo's source is distributed under the MIT License in `LICENSE`. This notice describes the software and services the app uses. It does not grant rights to those services, their models, or their trademarks.

## System components

- **zlib**. The SwiftPM system library target `CZlib` imports the SDK header `zlib.h` and links the system library with `-lz`. Shengmo uses it for gzip frames. The source tree contains a module map and an include shim. The app does not bundle a separate copy of zlib. See the [zlib project](https://www.zlib.net/) and [zlib license](https://www.zlib.net/zlib_license.html).
- **Apple SDKs and frameworks**. The app uses macOS frameworks including AppKit, SwiftUI, InputMethodKit, Carbon, AVFoundation, Speech and Security. System fonts and symbols are requested at runtime. The app icon is drawn by `Packaging/make-icon.swift`. Apple SDKs are obtained separately through Apple's developer tools.

## Optional services

Apple on-device speech recognition requires a supported device and language. Qwen and Fun-ASR use Alibaba Cloud Model Studio. Doubao uses Volcengine. No provider model weights, cloud credentials or subscriptions are included. Users supply their own service access. Each provider's terms and charges apply independently.

## Test data and build tools

The small binary test responses under `Tests/ShengmoCoreTests/Fixtures` are generated examples. Their format and purpose are documented alongside them. They contain no production recording. The README demo uses synthetic recognition events.

The GitHub workflow uses [actions/checkout](https://github.com/actions/checkout). This action runs in CI and is not part of the macOS app.

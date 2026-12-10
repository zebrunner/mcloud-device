# Zebrunner MCloud Device

- Runs the provider of [STF](https://github.com/zebrunner/stf) for one device: `stf provider` for Android, `stf ios-device` for iOS and tvOS.
- Waits for the STF services of the head (and for usbmuxd and WebDriverAgent of an iOS device) before it starts the provider.
- Based on the STF image `public.ecr.aws/zebrunner/stf`, with go-ios and websocat.

The image is a part of [Zebrunner MCloud](https://github.com/zebrunner/mcloud), the device farm of [Zebrunner](https://zebrunner.com/): a container of every device of a device host, started by [mcloud-agent](https://github.com/zebrunner/mcloud-agent).

The source code, the documentation and the issues: [zebrunner/mcloud-device](https://github.com/zebrunner/mcloud-device). The license: [Apache License 2.0](https://github.com/zebrunner/mcloud-device/blob/develop/LICENSE).

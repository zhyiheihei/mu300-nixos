# firmware

Blobs read off the device's stock firmware image; the rootfs builder installs
them to `/lib/firmware`. `SHA256SUMS` is verified by `mu300-invariants.sh` and
`mu300-deploy`.

| File | Source |
| --- | --- |
| `wcnmodem.bin`, `wifi_board_config*.ini`, `bt_configure_*.ini` | WCN / SC2355 Wi-Fi + Bluetooth firmware and board calibration from the stock `/vendor/firmware` |
| `gnssmodem.bin` | GNSS modem firmware from the stock image |
| `regulatory.db`, `regulatory.db.p7s` | wireless-regdb regulatory database |

The vendor blobs are proprietary Unisoc/board blobs dumped from this device;
no license is granted for redistribution.

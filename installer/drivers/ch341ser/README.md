# CH340 USB-serial driver (WCH CH341SER)

The reader's USB-UART adapter is a WCH CH340 (`USB\VID_1A86&PID_7523`). Windows Update
installs a driver for it on some PCs but not all. Without one, the adapter shows up in
Device Manager with a warning sign and gets no COM port. The installer's "Install the
reader's USB driver" task adds this package to the driver store with
`pnputil /add-driver CH341SER.INF /install`. It asks for admin rights only for that step.

These files are WCH's signed package, unmodified: the `WIN 1X` folder (Windows 10/11) of
`CH341SER.ZIP` from <https://www.wch-ic.com/downloads/CH341SER_ZIP.html>.

| | |
|---|---|
| Driver version (INF `DriverVer`) | 4.0.2026.02 (02/11/2026) |
| Downloaded | 2026-11-30 |
| `CH341SER.ZIP` SHA-256 | `59967d9ce371d0bf3df02dec0b66c8dfbf9ca576da0572ff4404148a7c381807` |

All files listed in the INF must stay together: `CH341SER.CAT` signs the whole set, and
`pnputil` rejects the package if one is missing or changed.

## Updating

1. Download `CH341SER.ZIP` from the page above and replace these files with its `WIN 1X`
   folder.
2. Update the table above.
3. The installer compares the file version of `CH341S64.sys` here with the copies in
   `%SystemRoot%\System32\drivers` and the driver store: PCs with none get "Install the
   reader's USB driver", PCs with only older ones get "Update the reader's USB driver". The
   version shown is read from the INF's `DriverVer`. Nothing else needs changing.
4. Run the release dry run. `installer/test-install.ps1` checks that the package installs
   into the driver store.

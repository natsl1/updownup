# Development host
Inspected on 2026-11-25. `system_profiler SPHardwareDataType` reports MacBook Pro Mac17,8, Apple M5 Pro, 24 GB. `sw_vers` reports macOS 27.0.1 (26A434), arm64. Swift 6.4.2 and Xcode are installed.

The I/O Registry contains two built-in SPU endpoints with vendor usage page 65280, products accel (usage 3) and gyro (usage 9). Each device lists ReportInterval 8000. Its child driver lists interval 0 at inspection. These are registry properties. Callback delivery, physical accuracy, noise and sustained power draw require separate measurements.

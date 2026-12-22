# Metrics Logger

## Purpose

- Record resource use and drive health for local reports.

## Ownership

- `MetricsLogger.ahk` owns collection settings, timers, app grouping, and the report window.
- `WindowsMetricsSource.ahk` reads Windows memory, page file, and process counters.
- `WindowsMetricsCommand.ahk` runs smartctl with a time limit and reads its output without a console window.
- `MetricsSmartData.ahk` reads SMART values from smartctl JSON.
- `WindowsMetricsHistory.ahk` uses Windows SQLite to store and read hourly summaries.

## Local Contracts

- Enable **Collect metrics** in Metrics Logger settings. Set **Path to smartctl.exe** to enable drive collection. The account that runs Haribol must have access to the drives.
- Sample Windows every minute and SMART every five minutes while Haribol runs. Store history in `metrics-history.sqlite3` beside the active config.
- Group apps by executable path. Use process ID and start time together for counter changes. Private RAM needs a Windows version that supports `PROCESS_MEMORY_COUNTERS_EX2`. Commit and system page file use are separate values. Windows process write I/O includes network and device I/O.
- Convert NVMe write units to bytes. For ATA, use the standard Logical Sectors Written counter and the reported logical sector size when available. Leave missing values out of the report.
- Keep UTC hour summaries. Use the hour of the later sample for counter changes. Skip the first interval after collection starts, after a counter goes down, or after a gap greater than two sample periods. Memory averages use the available samples only.
- Keep OS calls in the Windows modules. The data format and reports must not depend on Windows counter names.

## Work Guidance

- Use **Metrics Report** in the tray menu. Select Hour, Day, or Month, and use Previous and Next to change the period.
- The settings page (ui/src/metrics) shows Overview, Programs, and Drives. It reads the history through `GetHistoryJson`: a new read-only connection, fixed queries with bound values, at most 32 days and 20000 rows. Keep `HISTORY_SQL` equal to `METRICS_SQL` in ui/src/metrics/history.ts.
- The drive cards show the volumes of each disk now through `GetDriveVolumesJson` (`WindowsDriveVolumes.ahk`): DeviceIoControl only, no WMI and no administrator rights; network and CD drives are not read; a reply is kept 30 seconds. NVMe serial numbers come from the controller data, so they match the SMART names. A history drive gets volumes only by serial number (`ui/src/metrics/drives.ts`). Volumes of programs (not `\Device\HarddiskVolumeN`) belong to no disk. Sizes are never written to the history.

## Verification

- Review the counter units, SQLite writes, report totals, and timer and process cleanup.

## Child DOX Index

- No child DOX files.

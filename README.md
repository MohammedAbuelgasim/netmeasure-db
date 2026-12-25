# NetMeasure DB

A PostgreSQL database schema for storing and managing internet speed test data.

NetMeasure DB is a database design project for a fictional internet speed test tool. It demonstrates how test sessions, measurements, events, network details, device details, and raw result payloads can be organized in PostgreSQL.

> **Project scope:** This repository contains the database schema and documentation only. It does not include an application, a measurement engine, or real-world test data.

## Requirements

- PostgreSQL 15 or newer

## Repository contents

| File                    | Description                                                     |
| ----------------------- | --------------------------------------------------------------- |
| `speed_test_schema.sql` | Database schema, constraints, triggers, and submission function |
| `README.md`             | Project documentation                                           |
| `LICENSE`               | MIT License                                                     |

## Database structure

| Table          | Stores                                                      |
| -------------- | ----------------------------------------------------------- |
| `servers`      | Test servers                                                |
| `networks`     | Network types, such as mobile, Wi-Fi, Ethernet, and unknown |
| `devices`      | Device and software combinations                            |
| `tests`        | One row per speed test                                      |
| `measurements` | Download, upload, ping, and jitter values                   |
| `test_events`  | Events that occur during a test                             |
| `raw_payloads` | Raw test results stored as JSON                             |

A server, network, or device can be associated with many tests. Each test can have multiple measurements, events, and raw payloads.

```mermaid
erDiagram
    servers |o--o{ tests : hosts
    networks |o--o{ tests : used_by
    devices |o--o{ tests : runs
    tests ||--o{ measurements : has
    tests ||--o{ test_events : logs
    tests ||--o{ raw_payloads : stores
```

## Features

- Foreign keys and check constraints to help maintain data integrity.
- Metric/unit validation, such as `Mbps` for throughput and `ms` for latency-based measurements.
- A trigger that prevents the status of a finished test from being changed.
- A `submit_test()` function that accepts a complete test as JSON and saves it in one database transaction.
- Idempotent submission by `test_id`: submitting the same test ID again does not create duplicate test data.

## Setup

Create the database:

```bash
createdb speedtest
```

Apply the schema:

```bash
psql -d speedtest -v ON_ERROR_STOP=1 -f speed_test_schema.sql
```

These commands assume PostgreSQL is installed and the command-line tools are available in your terminal. You may also create the database and execute the SQL file using a PostgreSQL client such as pgAdmin.

## Example

The following example uses fictional values:

```sql
SELECT submit_test('{
  "test_id": "11111111-1111-1111-1111-111111111111",
  "started_at": "2026-01-01T10:00:00Z",
  "finished_at": "2026-01-01T10:00:20Z",
  "status": "completed",
  "engine": "demo",
  "network": {"type": "wifi"},
  "device": {"platform": "web"},
  "measurements": [
    {
      "metric": "download",
      "value": 5.0,
      "measured_at": "2026-01-01T10:00:10Z"
    },
    {
      "metric": "ping",
      "value": 80,
      "measured_at": "2026-01-01T10:00:02Z"
    }
  ]
}');

SELECT metric, value, unit
FROM measurements
ORDER BY metric;
```

Expected result:

| metric   | value | unit |
| -------- | ----- | ---- |
| download | 5     | Mbps |
| ping     | 80    | ms   |

The example assumes that the `submit_test()` function and the schema have been created successfully.

## License

This project is licensed under the [MIT License](LICENSE).

Copyright (c) 2026 Mohammed Abuelgasim.

## Author

**Mohammed Abuelgasim**

Original creator and designer of NetMeasure DB.

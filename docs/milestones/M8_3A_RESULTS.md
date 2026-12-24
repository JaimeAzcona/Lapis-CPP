# M8.3a · Counted isolation results · 2026-12-24

Complete output of `measure-isolation.ps1 -Report` for the counted run on product commit `900b7bb`. Nothing was left out or repeated. The [handoff](M8_3A_HANDOFF.md) defines the scenarios, columns and rules and discusses the results.

- Times are in milliseconds. *Increase* is graph-on p95 minus the lower of the two control p95 values.
- `over`: the latency limit is exceeded. `stall`: a wait of the UI thread over 50 ms was seen, whatever its cause. `stall` replaces `over` in the table when both apply. Brackets around a result mean that the scenario is not judged.
- *M7 unprotected* has 6 samples for each command, 120 or 480 for typing. With 6 samples p95 is the maximum, so it shows the size of the problem and is not a control.
- The rows `off`, `edit-off` and `burst-off` are the candidate without graph requests.
- 28 rows and sets do not pass: 22 table rows, 4 of them without any graph request, and the graph tick limit in each of the 6 sets.

## Test peer

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 16m-over-cap | completion | 120 | 14.5 | 14.2 | 16.0 / 31.4 / 31.8 | 17.3 | 20.0 | pass | 1 / 0 / 8 | 0 / 0 / 0 |  |
| 16m-over-cap | definition | 120 | 25.0 | 22.6 | 30.8 / 37.2 / 47.5 | 14.7 | 20.0 | pass | 4 / 9 / 17 | 0 / 0 / 0 |  |
| 16m-over-cap | rename | 120 | 20.9 | 21.0 | 22.5 / 25.8 / 31.0 | 4.9 | 20.0 | pass | 21 / 22 / 21 | 0 / 0 / 0 |  |
| 256k | completion | 120 | 14.5 | 14.2 | 15.3 / 16.0 / 20.1 | 1.8 | 20.0 | pass | 1 / 0 / 1 | 0 / 0 / 0 | 45.5 (6) |
| 256k | definition | 120 | 25.0 | 22.6 | 15.5 / 22.2 / 29.6 | -0.4 | 20.0 | pass | 4 / 9 / 4 | 0 / 0 / 0 | 45.6 (6) |
| 256k | rename | 120 | 20.9 | 21.0 | 13.9 / 16.2 / 18.0 | -4.7 | 20.0 | pass | 21 / 22 / 21 | 0 / 0 / 0 | 38.7 (6) |
| 2m-4k-pieces | completion | 120 | 14.5 | 14.2 | 15.5 / 22.2 / 22.5 | 8.0 | 20.0 | pass | 1 / 0 / 2 | 0 / 0 / 0 | 204.8 (6) |
| 2m-4k-pieces | definition | 120 | 25.0 | 22.6 | 15.7 / 30.2 / 32.6 | 7.6 | 20.0 | pass | 4 / 9 / 6 | 0 / 0 / 0 | 204.4 (6) |
| 2m-4k-pieces | rename | 120 | 20.9 | 21.0 | 17.0 / 19.2 / 20.6 | -1.7 | 20.0 | pass | 21 / 22 / 19 | 0 / 0 / 0 | 207.1 (6) |
| 2m-delay10 | completion | 120 | 14.5 | 14.2 | 22.1 / 31.4 / 32.0 | 17.2 | 20.0 | pass | 1 / 0 / 5 | 0 / 0 / 0 | 202.7 (6) |
| 2m-delay10 | definition | 120 | 25.0 | 22.6 | 31.0 / 38.0 / 38.5 | 15.4 | 20.0 | pass | 4 / 9 / 11 | 0 / 0 / 0 | 189.0 (6) |
| 2m-delay10 | rename | 120 | 20.9 | 21.0 | 25.0 / 28.1 / 31.5 | 7.3 | 20.0 | pass | 21 / 22 / 27 | 0 / 0 / 0 | 223.7 (6) |
| 2m-drip | type-first | 120 | 6.9 | 6.8 | 4.9 / 8.0 / 9.8 | 1.2 | 2.0 | pass | 1 / 1 / 0 | 0 / 0 / 0 | 5.7 (120) |
| 2m-drip | type-next | 480 | 3.9 | 2.2 | 1.4 / 2.6 / 15.0 | 0.4 | 2.0 | pass | 8 / 9 / 7 | 0 / 0 / 0 | 3.7 (480) |
| 2m-nested-two-roots | completion | 120 | 14.5 | 14.2 | 11.0 / 16.1 / 22.4 | 1.9 | 20.0 | pass | 1 / 0 / 2 | 0 / 0 / 0 | 898.6 (6) |
| 2m-nested-two-roots | definition | 120 | 25.0 | 22.6 | 15.7 / 28.8 / 35.3 | 6.2 | 20.0 | pass | 4 / 9 / 6 | 0 / 0 / 0 | 884.1 (6) |
| 2m-nested-two-roots | rename | 120 | 20.9 | 21.0 | 15.4 / 17.3 / 24.3 | -3.6 | 20.0 | pass | 21 / 22 / 27 | 0 / 0 / 0 | 805.6 (6) |
| 2m-utf8 | completion | 120 | 14.5 | 14.2 | 15.4 / 16.0 / 16.2 | 1.8 | 20.0 | pass | 1 / 0 / 1 | 0 / 0 / 0 | 156.6 (6) |
| 2m-utf8 | definition | 120 | 25.0 | 22.6 | 15.6 / 23.7 / 29.7 | 1.2 | 20.0 | pass | 4 / 9 / 5 | 0 / 0 / 0 | 162.0 (6) |
| 2m-utf8 | rename | 120 | 20.9 | 21.0 | 14.5 / 17.0 / 19.6 | -3.9 | 20.0 | pass | 21 / 22 / 19 | 0 / 0 / 0 | 166.1 (6) |
| 8m | completion | 120 | 14.5 | 14.2 | 15.6 / 22.3 / 31.5 | 8.1 | 20.0 | pass | 1 / 0 / 3 | 0 / 0 / 0 | 721.9 (6) |
| 8m | definition | 120 | 25.0 | 22.6 | 22.0 / 31.5 / 34.6 | 8.9 | 20.0 | pass | 4 / 9 / 10 | 0 / 0 / 0 | 685.4 (6) |
| 8m | rename | 120 | 20.9 | 21.0 | 18.1 / 21.0 / 24.4 | 0.1 | 20.0 | pass | 21 / 22 / 43 | 0 / 0 / 0 | 725.2 (6) |
| 8m-string | completion | 120 | 14.5 | 14.2 | 15.6 / 22.4 / 22.8 | 8.2 | 20.0 | pass | 1 / 0 / 2 | 0 / 0 / 0 | 141.4 (6) |
| 8m-string | definition | 120 | 25.0 | 22.6 | 22.0 / 31.7 / 33.1 | 9.1 | 20.0 | pass | 4 / 9 / 11 | 0 / 0 / 0 | 140.9 (6) |
| 8m-string | rename | 120 | 20.9 | 21.0 | 18.3 / 20.9 / 22.7 | 0.0 | 20.0 | pass | 21 / 22 / 22 | 0 / 0 / 0 | 171.2 (6) |
| 8m-two-roots | completion | 120 | 14.5 | 14.2 | 15.9 / 22.6 / 30.3 | 8.5 | 20.0 | pass | 1 / 0 / 9 | 0 / 0 / 0 | 1,026.0 (6) |
| 8m-two-roots | definition | 120 | 25.0 | 22.6 | 21.7 / 31.5 / 32.3 | 8.9 | 20.0 | pass | 4 / 9 / 8 | 0 / 0 / 0 | 1,070.5 (6) |
| 8m-two-roots | rename | 120 | 20.9 | 21.0 | 19.0 / 21.9 / 25.3 | 1.0 | 20.0 | pass | 21 / 22 / 19 | 0 / 0 / 0 | 1,013.9 (6) |
| 8m-two-roots | type-first | 120 | 6.9 | 6.8 | 4.8 / 7.0 / 8.5 | 0.2 | 2.0 | pass | 1 / 1 / 0 | 0 / 0 / 0 | 85.8 (120) |
| 8m-two-roots | type-next | 480 | 3.9 | 2.2 | 1.4 / 2.3 / 12.0 | 0.1 | 2.0 | pass | 8 / 9 / 2 | 0 / 0 / 0 | 4.8 (480) |
| burst-2m | completion | 120 | 98.9 | 98.7 | 84.9 / 100.5 / 103.8 | 1.9 | 20.0 | pass | 19 / 7 / 9 | 0 / 0 / 0 | 251.5 (6) |
| burst-2m | definition | 120 | 99.6 | 99.9 | 88.0 / 101.3 / 111.1 | 1.7 | 20.0 | pass | 8 / 14 / 21 | 0 / 0 / 0 | 251.0 (6) |
| burst-2m | rename | 120 | 26.9 | 29.2 | 16.8 / 28.4 / 33.8 | 1.5 | 20.0 | pass | 29 / 29 / 35 | 0 / 0 / 0 | 190.0 (6) |
| burst-off | completion | 120 | 98.9 | 98.7 | 83.3 / 98.7 / 105.0 | 0.0 | 20.0 | pass | 19 / 7 / 7 | 0 / 0 / 0 |  |
| burst-off | definition | 120 | 99.6 | 99.9 | 91.1 / 99.9 / 113.4 | 0.3 | 20.0 | pass | 8 / 14 / 14 | 0 / 0 / 0 |  |
| burst-off | rename | 120 | 26.9 | 29.2 | 16.1 / 29.2 / 31.4 | 2.3 | 20.0 | pass | 29 / 29 / 29 | 0 / 0 / 0 |  |
| delay40 | completion | 120 | 14.5 | 14.2 | 47.4 / 57.5 / 60.6 | 43.3 | 20.0 | (over) | 1 / 0 / 5 | 0 / 0 / 0 |  |
| delay40 | definition | 120 | 25.0 | 22.6 | 60.3 / 63.6 / 69.3 | 41.0 | 20.0 | (over) | 4 / 9 / 13 | 0 / 0 / 0 |  |
| delay40 | rename | 120 | 20.9 | 21.0 | 54.4 / 57.0 / 63.5 | 36.1 | 20.0 | (stall) | 21 / 22 / 56 | 0 / 0 / 1 (1) |  |
| off | completion | 120 | 14.5 | 14.2 | 13.3 / 14.2 / 19.4 | 0.0 | 20.0 | pass | 1 / 0 / 0 | 0 / 0 / 0 |  |
| off | definition | 120 | 25.0 | 22.6 | 13.7 / 22.6 / 30.1 | 0.0 | 20.0 | pass | 4 / 9 / 9 | 0 / 0 / 0 |  |
| off | rename | 120 | 20.9 | 21.0 | 13.1 / 21.0 / 26.1 | 0.1 | 20.0 | pass | 21 / 22 / 22 | 0 / 0 / 0 |  |
| off | type-first | 120 | 6.9 | 6.8 | 4.8 / 6.8 / 9.6 | 0.0 | 2.0 | pass | 1 / 1 / 1 | 0 / 0 / 0 |  |
| off | type-next | 480 | 3.9 | 2.2 | 1.4 / 2.2 / 6.9 | 0.0 | 2.0 | pass | 8 / 9 / 9 | 0 / 0 / 0 |  |

- fixed slice, candidate: 55,753, over 2 ms 5, over 8 ms 0, longest 6.9 ms
- fixed slice, M7: 20,113, over 2 ms 0, over 8 ms 0, longest 1.8 ms
- graph ticks, candidate: 737,004, over 2 ms 5, over 8 ms 1, longest 12.6 ms
- The limit of 8 ms for a graph tick is exceeded

## clangd, C++, background index off

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| edit-incoming | completion | 120 | 46.7 | 31.9 | 16.1 / 31.8 / 62.4 | -0.1 | 20.0 | pass | 8 / 2 / 8 | 0 / 0 / 0 | 46.0 (6) |
| edit-incoming | definition | 120 | 31.3 | 34.0 | 15.7 / 31.5 / 46.2 | 0.2 | 20.0 | pass | 12 / 27 / 16 | 0 / 0 / 0 | 47.3 (6) |
| edit-incoming | rename | 120 | 30.8 | 27.6 | 21.6 / 25.6 / 32.0 | -2.0 | 20.0 | pass | 59 / 57 / 47 | 1 (1) / 1 (1) / 0 | 27.7 (6) |
| edit-off | completion | 120 | 46.7 | 31.9 | 15.3 / 31.9 / 62.6 | 0.0 | 20.0 | pass | 8 / 2 / 2 | 0 / 0 / 0 |  |
| edit-off | definition | 120 | 31.3 | 34.0 | 21.2 / 34.0 / 47.6 | 2.8 | 20.0 | pass | 12 / 27 / 27 | 0 / 0 / 0 |  |
| edit-off | rename | 120 | 30.8 | 27.6 | 23.4 / 27.6 / 35.9 | 0.0 | 20.0 | stall | 59 / 57 / 57 | 1 (1) / 1 (1) / 1 (1) |  |
| edit-references | completion | 120 | 46.7 | 31.9 | 16.1 / 38.4 / 62.7 | 6.5 | 20.0 | pass | 8 / 2 / 22 | 0 / 0 / 0 | 31.0 (6) |
| edit-references | definition | 120 | 31.3 | 34.0 | 15.8 / 30.8 / 31.5 | -0.4 | 20.0 | pass | 12 / 27 / 9 | 0 / 0 / 0 | 44.4 (6) |
| edit-references | rename | 120 | 30.8 | 27.6 | 22.3 / 27.6 / 34.9 | 0.0 | 20.0 | stall | 59 / 57 / 79 | 1 (1) / 1 (1) / 3 (3) | 26.0 (6) |
| incoming | completion | 120 | 31.3 | 31.1 | 16.1 / 31.9 / 46.7 | 0.8 | 20.0 | pass | 1 / 1 / 4 | 0 / 0 / 0 | 31.3 (6) |
| incoming | definition | 120 | 26.1 | 25.9 | 15.6 / 31.1 / 32.0 | 5.1 | 20.0 | pass | 11 / 6 / 5 | 0 / 0 / 0 | 31.8 (6) |
| incoming | rename | 120 | 19.9 | 17.6 | 14.1 / 16.6 / 21.2 | -1.1 | 20.0 | pass | 69 / 22 / 19 | 1 (0) / 0 / 0 | 16.7 (6) |
| off | completion | 120 | 31.3 | 31.1 | 15.5 / 31.1 / 31.7 | 0.0 | 20.0 | pass | 1 / 1 / 1 | 0 / 0 / 0 |  |
| off | definition | 120 | 26.1 | 25.9 | 12.4 / 25.9 / 27.9 | 0.0 | 20.0 | pass | 11 / 6 / 6 | 0 / 0 / 0 |  |
| off | rename | 120 | 19.9 | 17.6 | 14.5 / 17.6 / 23.7 | 0.0 | 20.0 | pass | 69 / 22 / 22 | 1 (0) / 0 / 0 |  |
| outline | completion | 120 | 31.3 | 31.1 | 16.0 / 22.5 / 31.9 | -8.6 | 20.0 | pass | 1 / 1 / 4 | 0 / 0 / 0 | 22.9 (6) |
| outline | definition | 120 | 26.1 | 25.9 | 15.5 / 31.4 / 32.0 | 5.5 | 20.0 | pass | 11 / 6 / 5 | 0 / 0 / 0 | 29.1 (6) |
| outline | rename | 120 | 19.9 | 17.6 | 14.3 / 16.5 / 19.0 | -1.2 | 20.0 | pass | 69 / 22 / 20 | 1 (0) / 0 / 0 | 22.0 (6) |
| references | completion | 120 | 31.3 | 31.1 | 16.0 / 31.9 / 47.3 | 0.8 | 20.0 | pass | 1 / 1 / 10 | 0 / 0 / 0 | 31.3 (6) |
| references | definition | 120 | 26.1 | 25.9 | 15.5 / 31.7 / 32.0 | 5.7 | 20.0 | pass | 11 / 6 / 6 | 0 / 0 / 0 | 31.5 (6) |
| references | rename | 120 | 19.9 | 17.6 | 14.4 / 17.1 / 26.6 | -0.5 | 20.0 | pass | 69 / 22 / 20 | 1 (0) / 0 / 0 | 15.9 (6) |
| symbols | completion | 120 | 31.3 | 31.1 | 15.9 / 32.0 / 32.5 | 0.9 | 20.0 | pass | 1 / 1 / 1 | 0 / 0 / 0 | 30.2 (6) |
| symbols | definition | 120 | 26.1 | 25.9 | 15.5 / 16.6 / 31.9 | -9.3 | 20.0 | pass | 11 / 6 / 7 | 0 / 0 / 0 | 20.1 (6) |
| symbols | rename | 120 | 19.9 | 17.6 | 14.3 / 17.6 / 22.8 | -0.1 | 20.0 | pass | 69 / 22 / 22 | 1 (0) / 0 / 0 | 25.1 (6) |

- fixed slice, candidate: 68,411, over 2 ms 8, over 8 ms 3, longest 9.7 ms
- fixed slice, M7: 15,629, over 2 ms 4, over 8 ms 0, longest 6.1 ms
- graph ticks, candidate: 647,927, over 2 ms 10, over 8 ms 2, longest 16.7 ms
- The limit of 8 ms for a graph tick is exceeded

## clangd, C++, background index on

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| edit-incoming | completion | 120 | 46.8 | 46.5 | 31.4 / 73.0 / 94.7 | 26.5 | 20.0 | over | 13 / 4 / 33 | 0 / 0 / 0 | 110.3 (6) |
| edit-incoming | definition | 120 | 32.7 | 30.1 | 15.6 / 30.5 / 55.6 | 0.4 | 20.0 | pass | 29 / 21 / 10 | 0 / 0 / 0 | 53.7 (6) |
| edit-incoming | rename | 120 | 30.3 | 28.1 | 21.5 / 35.4 / 49.9 | 7.3 | 20.0 | stall | 42 / 54 / 55 | 0 / 3 (3) / 1 (1) | 81.7 (6) |
| edit-off | completion | 120 | 46.8 | 46.5 | 15.3 / 46.5 / 64.7 | 0.0 | 20.0 | pass | 13 / 4 / 4 | 0 / 0 / 0 |  |
| edit-off | definition | 120 | 32.7 | 30.1 | 21.8 / 30.1 / 35.2 | 0.0 | 20.0 | pass | 29 / 21 / 21 | 0 / 0 / 0 |  |
| edit-off | rename | 120 | 30.3 | 28.1 | 23.1 / 28.1 / 32.4 | 0.0 | 20.0 | stall | 42 / 54 / 54 | 0 / 3 (3) / 3 (3) |  |
| edit-references | completion | 120 | 46.8 | 46.5 | 16.8 / 32.2 / 46.7 | -14.3 | 20.0 | pass | 13 / 4 / 26 | 0 / 0 / 0 | 30.2 (6) |
| edit-references | definition | 120 | 32.7 | 30.1 | 16.1 / 30.3 / 31.3 | 0.2 | 20.0 | pass | 29 / 21 / 9 | 0 / 0 / 0 | 38.4 (6) |
| edit-references | rename | 120 | 30.3 | 28.1 | 22.2 / 27.8 / 44.0 | -0.3 | 20.0 | stall | 42 / 54 / 76 | 0 / 3 (3) / 4 (4) | 25.4 (6) |
| incoming | completion | 120 | 31.4 | 31.4 | 31.5 / 48.0 / 63.2 | 16.6 | 20.0 | pass | 7 / 2 / 10 | 0 / 0 / 0 | 95.1 (6) |
| incoming | definition | 120 | 27.1 | 25.7 | 15.6 / 31.5 / 47.4 | 5.8 | 20.0 | pass | 11 / 6 / 9 | 0 / 0 / 0 | 38.9 (6) |
| incoming | rename | 120 | 18.8 | 21.5 | 14.1 / 20.5 / 33.5 | 1.7 | 20.0 | pass | 21 / 34 / 39 | 0 / 0 / 0 | 78.4 (6) |
| off | completion | 120 | 31.4 | 31.4 | 15.5 / 31.4 / 32.0 | 0.1 | 20.0 | pass | 7 / 2 / 2 | 0 / 0 / 0 |  |
| off | definition | 120 | 27.1 | 25.7 | 12.9 / 25.7 / 27.8 | 0.0 | 20.0 | pass | 11 / 6 / 6 | 0 / 0 / 0 |  |
| off | rename | 120 | 18.8 | 21.5 | 14.2 / 21.5 / 26.7 | 2.7 | 20.0 | pass | 21 / 34 / 34 | 0 / 0 / 0 |  |
| outline | completion | 120 | 31.4 | 31.4 | 15.9 / 17.0 / 31.8 | -14.4 | 20.0 | pass | 7 / 2 / 7 | 0 / 0 / 0 | 27.7 (6) |
| outline | definition | 120 | 27.1 | 25.7 | 15.5 / 31.3 / 31.8 | 5.6 | 20.0 | pass | 11 / 6 / 5 | 0 / 0 / 0 | 30.0 (6) |
| outline | rename | 120 | 18.8 | 21.5 | 14.3 / 17.2 / 19.3 | -1.6 | 20.0 | pass | 21 / 34 / 18 | 0 / 0 / 0 | 16.6 (6) |
| references | completion | 120 | 31.4 | 31.4 | 15.9 / 31.7 / 31.9 | 0.3 | 20.0 | pass | 7 / 2 / 2 | 0 / 0 / 0 | 31.4 (6) |
| references | definition | 120 | 27.1 | 25.7 | 15.6 / 31.6 / 32.2 | 5.9 | 20.0 | pass | 11 / 6 / 4 | 0 / 0 / 0 | 31.9 (6) |
| references | rename | 120 | 18.8 | 21.5 | 14.5 / 17.8 / 22.1 | -1.0 | 20.0 | pass | 21 / 34 / 19 | 0 / 0 / 0 | 15.8 (6) |
| symbols | completion | 120 | 31.4 | 31.4 | 16.1 / 32.0 / 48.0 | 0.6 | 20.0 | pass | 7 / 2 / 5 | 0 / 0 / 0 | 30.9 (6) |
| symbols | definition | 120 | 27.1 | 25.7 | 15.4 / 16.1 / 31.4 | -9.6 | 20.0 | pass | 11 / 6 / 3 | 0 / 0 / 0 | 27.9 (6) |
| symbols | rename | 120 | 18.8 | 21.5 | 14.3 / 17.5 / 21.6 | -1.3 | 20.0 | pass | 21 / 34 / 20 | 0 / 0 / 0 | 23.4 (6) |

- fixed slice, candidate: 63,685, over 2 ms 8, over 8 ms 1, longest 18.2 ms
- fixed slice, M7: 15,726, over 2 ms 1, over 8 ms 1, longest 13.7 ms
- graph ticks, candidate: 617,097, over 2 ms 13, over 8 ms 1, longest 22.3 ms
- The limit of 8 ms for a graph tick is exceeded

## clangd, C, background index off

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| edit-incoming | completion | 120 | 46.1 | 46.7 | 15.9 / 42.0 / 63.5 | -4.1 | 20.0 | pass | 3 / 9 / 16 | 0 / 0 / 0 | 61.1 (6) |
| edit-incoming | definition | 120 | 30.0 | 31.6 | 15.9 / 31.2 / 31.9 | 1.2 | 20.0 | pass | 28 / 15 / 10 | 0 / 0 / 0 | 32.4 (6) |
| edit-incoming | rename | 120 | 29.9 | 27.7 | 21.7 / 26.6 / 42.4 | -1.0 | 20.0 | stall | 41 / 58 / 59 | 0 / 3 (3) / 1 (1) | 29.6 (6) |
| edit-off | completion | 120 | 46.1 | 46.7 | 15.2 / 46.7 / 62.6 | 0.6 | 20.0 | pass | 3 / 9 / 9 | 0 / 0 / 0 |  |
| edit-off | definition | 120 | 30.0 | 31.6 | 18.7 / 31.6 / 45.9 | 1.6 | 20.0 | pass | 28 / 15 / 15 | 0 / 0 / 0 |  |
| edit-off | rename | 120 | 29.9 | 27.7 | 23.4 / 27.7 / 32.1 | 0.0 | 20.0 | stall | 41 / 58 / 58 | 0 / 3 (3) / 3 (3) |  |
| edit-references | completion | 120 | 46.1 | 46.7 | 16.2 / 33.3 / 54.2 | -12.8 | 20.0 | pass | 3 / 9 / 20 | 0 / 0 / 0 | 18.6 (6) |
| edit-references | definition | 120 | 30.0 | 31.6 | 15.6 / 30.8 / 36.0 | 0.8 | 20.0 | pass | 28 / 15 / 18 | 0 / 0 / 0 | 31.4 (6) |
| edit-references | rename | 120 | 29.9 | 27.7 | 22.0 / 26.6 / 33.0 | -1.1 | 20.0 | stall | 41 / 58 / 63 | 0 / 3 (3) / 1 (1) | 26.8 (6) |
| incoming | completion | 120 | 31.2 | 31.1 | 15.9 / 31.7 / 32.2 | 0.6 | 20.0 | pass | 4 / 3 / 5 | 0 / 0 / 0 | 30.6 (6) |
| incoming | definition | 120 | 26.2 | 26.3 | 15.5 / 31.4 / 31.8 | 5.2 | 20.0 | pass | 7 / 14 / 5 | 0 / 0 / 0 | 31.6 (6) |
| incoming | rename | 120 | 21.0 | 19.0 | 14.2 / 17.4 / 19.6 | -1.6 | 20.0 | pass | 20 / 24 / 19 | 0 / 0 / 0 | 20.5 (6) |
| off | completion | 120 | 31.2 | 31.1 | 15.4 / 31.1 / 32.0 | 0.0 | 20.0 | pass | 4 / 3 / 3 | 0 / 0 / 0 |  |
| off | definition | 120 | 26.2 | 26.3 | 12.8 / 26.3 / 32.8 | 0.1 | 20.0 | pass | 7 / 14 / 14 | 0 / 0 / 0 |  |
| off | rename | 120 | 21.0 | 19.0 | 14.3 / 19.0 / 24.6 | 0.0 | 20.0 | pass | 20 / 24 / 24 | 0 / 0 / 0 |  |
| outline | completion | 120 | 31.2 | 31.1 | 15.9 / 16.9 / 31.5 | -14.2 | 20.0 | pass | 4 / 3 / 1 | 0 / 0 / 0 | 30.8 (6) |
| outline | definition | 120 | 26.2 | 26.3 | 15.5 / 31.6 / 32.0 | 5.4 | 20.0 | pass | 7 / 14 / 3 | 0 / 0 / 0 | 30.9 (6) |
| outline | rename | 120 | 21.0 | 19.0 | 14.2 / 16.9 / 20.5 | -2.1 | 20.0 | pass | 20 / 24 / 22 | 0 / 0 / 0 | 19.2 (6) |
| references | completion | 120 | 31.2 | 31.1 | 15.9 / 30.5 / 33.1 | -0.6 | 20.0 | pass | 4 / 3 / 2 | 0 / 0 / 0 | 31.7 (6) |
| references | definition | 120 | 26.2 | 26.3 | 15.5 / 31.7 / 32.9 | 5.5 | 20.0 | pass | 7 / 14 / 4 | 0 / 0 / 0 | 31.6 (6) |
| references | rename | 120 | 21.0 | 19.0 | 14.1 / 16.8 / 20.6 | -2.2 | 20.0 | pass | 20 / 24 / 20 | 0 / 0 / 0 | 14.8 (6) |
| symbols | completion | 120 | 31.2 | 31.1 | 15.9 / 31.3 / 32.2 | 0.2 | 20.0 | pass | 4 / 3 / 2 | 0 / 0 / 0 | 31.4 (6) |
| symbols | definition | 120 | 26.2 | 26.3 | 15.5 / 15.9 / 32.2 | -10.3 | 20.0 | pass | 7 / 14 / 1 | 0 / 0 / 0 | 19.0 (6) |
| symbols | rename | 120 | 21.0 | 19.0 | 14.4 / 16.5 / 19.6 | -2.5 | 20.0 | pass | 20 / 24 / 19 | 0 / 0 / 0 | 18.0 (6) |

- fixed slice, candidate: 61,652, over 2 ms 12, over 8 ms 4, longest 16.7 ms
- fixed slice, M7: 15,791, over 2 ms 2, over 8 ms 0, longest 3.6 ms
- graph ticks, candidate: 620,330, over 2 ms 10, over 8 ms 1, longest 8.3 ms
- The limit of 8 ms for a graph tick is exceeded

## clangd, C, background index on

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| edit-incoming | completion | 120 | 31.1 | 46.2 | 30.8 / 64.6 / 93.7 | 33.5 | 20.0 | over | 15 / 16 / 23 | 0 / 0 / 0 | 111.4 (6) |
| edit-incoming | definition | 120 | 37.5 | 27.8 | 15.8 / 31.6 / 47.5 | 3.8 | 20.0 | pass | 24 / 12 / 7 | 0 / 0 / 0 | 42.0 (6) |
| edit-incoming | rename | 120 | 27.9 | 32.3 | 21.0 / 36.4 / 51.3 | 8.5 | 20.0 | stall | 44 / 51 / 56 | 0 / 1 (1) / 2 (2) | 105.2 (6) |
| edit-off | completion | 120 | 31.1 | 46.2 | 15.3 / 46.2 / 79.0 | 15.1 | 20.0 | pass | 15 / 16 / 16 | 0 / 0 / 0 |  |
| edit-off | definition | 120 | 37.5 | 27.8 | 18.5 / 27.8 / 39.6 | 0.0 | 20.0 | pass | 24 / 12 / 12 | 0 / 0 / 0 |  |
| edit-off | rename | 120 | 27.9 | 32.3 | 23.5 / 32.3 / 43.1 | 4.4 | 20.0 | stall | 44 / 51 / 51 | 0 / 1 (1) / 1 (1) |  |
| edit-references | completion | 120 | 31.1 | 46.2 | 16.0 / 37.9 / 55.2 | 6.8 | 20.0 | pass | 15 / 16 / 13 | 0 / 0 / 0 | 27.9 (6) |
| edit-references | definition | 120 | 37.5 | 27.8 | 15.5 / 31.0 / 31.6 | 3.2 | 20.0 | pass | 24 / 12 / 13 | 0 / 0 / 0 | 40.8 (6) |
| edit-references | rename | 120 | 27.9 | 32.3 | 22.6 / 27.9 / 49.5 | 0.1 | 20.0 | stall | 44 / 51 / 64 | 0 / 1 (1) / 1 (1) | 34.2 (6) |
| incoming | completion | 120 | 22.8 | 23.6 | 15.9 / 47.9 / 94.6 | 25.2 | 20.0 | over | 5 / 2 / 16 | 0 / 0 / 0 | 31.6 (6) |
| incoming | definition | 120 | 25.4 | 24.9 | 15.6 / 31.2 / 32.4 | 6.3 | 20.0 | pass | 10 / 5 / 2 | 0 / 0 / 0 | 38.4 (6) |
| incoming | rename | 120 | 20.3 | 19.3 | 14.0 / 24.3 / 31.5 | 5.0 | 20.0 | pass | 26 / 24 / 26 | 0 / 0 / 0 | 95.0 (6) |
| off | completion | 120 | 22.8 | 23.6 | 15.4 / 23.6 / 31.3 | 0.9 | 20.0 | pass | 5 / 2 / 2 | 0 / 0 / 0 |  |
| off | definition | 120 | 25.4 | 24.9 | 12.5 / 24.9 / 26.5 | 0.0 | 20.0 | pass | 10 / 5 / 5 | 0 / 0 / 0 |  |
| off | rename | 120 | 20.3 | 19.3 | 14.3 / 19.3 / 26.0 | 0.0 | 20.0 | pass | 26 / 24 / 24 | 0 / 0 / 0 |  |
| outline | completion | 120 | 22.8 | 23.6 | 15.9 / 17.4 / 32.2 | -5.3 | 20.0 | pass | 5 / 2 / 2 | 0 / 0 / 0 | 23.6 (6) |
| outline | definition | 120 | 25.4 | 24.9 | 15.5 / 31.6 / 32.7 | 6.7 | 20.0 | pass | 10 / 5 / 4 | 0 / 0 / 0 | 28.2 (6) |
| outline | rename | 120 | 20.3 | 19.3 | 14.1 / 17.6 / 23.7 | -1.7 | 20.0 | pass | 26 / 24 / 46 | 0 / 0 / 0 | 17.6 (6) |
| references | completion | 120 | 22.8 | 23.6 | 15.9 / 16.8 / 30.8 | -6.0 | 20.0 | pass | 5 / 2 / 3 | 0 / 0 / 0 | 31.3 (6) |
| references | definition | 120 | 25.4 | 24.9 | 15.5 / 31.6 / 32.1 | 6.6 | 20.0 | pass | 10 / 5 / 5 | 0 / 0 / 0 | 27.9 (6) |
| references | rename | 120 | 20.3 | 19.3 | 14.3 / 17.0 / 26.2 | -2.3 | 20.0 | pass | 26 / 24 / 20 | 0 / 0 / 0 | 29.6 (6) |
| symbols | completion | 120 | 22.8 | 23.6 | 15.8 / 16.9 / 31.8 | -5.9 | 20.0 | pass | 5 / 2 / 1 | 0 / 0 / 0 | 21.8 (6) |
| symbols | definition | 120 | 25.4 | 24.9 | 15.5 / 15.9 / 29.8 | -9.0 | 20.0 | pass | 10 / 5 / 3 | 0 / 0 / 0 | 20.4 (6) |
| symbols | rename | 120 | 20.3 | 19.3 | 14.2 / 16.4 / 19.2 | -2.9 | 20.0 | pass | 26 / 24 / 20 | 0 / 0 / 0 | 15.5 (6) |

- fixed slice, candidate: 68,546, over 2 ms 11, over 8 ms 1, longest 9.8 ms
- fixed slice, M7: 15,855, over 2 ms 0, over 8 ms 0, longest 1.7 ms
- graph ticks, candidate: 660,133, over 2 ms 7, over 8 ms 2, longest 26.0 ms
- The limit of 8 ms for a graph tick is exceeded

## Pyright, Python

| Scenario | Command | n | M7 p95 | Graph off p95 | Graph on p50 / p95 / max | Increase | Limit | Result | Longest stall M7 / off / on | Over 50 ms, in brackets begun before the command | M7 unprotected p95 (n) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| edit-incoming | completion | 120 | 46.8 | 31.1 | 78.9 / 110.6 / 139.8 | 79.4 | 20.0 | over | 29 / 3 / 21 | 0 / 0 / 0 | 155.1 (6) |
| edit-incoming | definition | 120 | 41.1 | 40.9 | 80.0 / 110.9 / 126.2 | 70.0 | 20.0 | over | 31 / 31 / 15 | 0 / 0 / 0 | 178.2 (6) |
| edit-incoming | rename | 120 | 35.8 | 36.5 | 50.6 / 84.5 / 134.6 | 48.7 | 20.0 | stall | 56 / 43 / 71 | 1 (1) / 0 / 4 (4) | 164.0 (6) |
| edit-off | completion | 120 | 46.8 | 31.1 | 15.3 / 31.1 / 46.7 | 0.0 | 20.0 | pass | 29 / 3 / 3 | 0 / 0 / 0 |  |
| edit-off | definition | 120 | 41.1 | 40.9 | 35.0 / 40.9 / 45.1 | 0.0 | 20.0 | pass | 31 / 31 / 31 | 0 / 0 / 0 |  |
| edit-off | rename | 120 | 35.8 | 36.5 | 30.4 / 36.5 / 42.8 | 0.7 | 20.0 | pass | 56 / 43 / 43 | 1 (1) / 0 / 0 |  |
| edit-references | completion | 120 | 46.8 | 31.1 | 46.8 / 79.1 / 110.9 | 48.0 | 20.0 | over | 29 / 3 / 10 | 0 / 0 / 0 | 95.3 (6) |
| edit-references | definition | 120 | 41.1 | 40.9 | 31.3 / 63.1 / 110.5 | 22.3 | 20.0 | over | 31 / 31 / 17 | 0 / 0 / 0 | 112.6 (6) |
| edit-references | rename | 120 | 35.8 | 36.5 | 20.0 / 28.2 / 33.8 | -7.6 | 20.0 | stall | 56 / 43 / 57 | 1 (1) / 0 / 8 (8) | 65.6 (6) |
| incoming | completion | 120 | 16.1 | 16.1 | 47.5 / 64.0 / 80.2 | 48.0 | 20.0 | over | 2 / 1 / 7 | 0 / 0 / 0 | 126.4 (6) |
| incoming | definition | 120 | 34.1 | 34.1 | 47.7 / 79.0 / 110.3 | 44.9 | 20.0 | over | 20 / 16 / 18 | 0 / 0 / 0 | 165.0 (6) |
| incoming | rename | 120 | 26.3 | 26.8 | 15.5 / 26.7 / 32.9 | 0.4 | 20.0 | pass | 31 / 40 / 22 | 0 / 0 / 0 | 100.5 (6) |
| off | completion | 120 | 16.1 | 16.1 | 15.5 / 16.1 / 17.3 | 0.0 | 20.0 | pass | 2 / 1 / 1 | 0 / 0 / 0 |  |
| off | definition | 120 | 34.1 | 34.1 | 21.9 / 34.1 / 38.0 | 0.0 | 20.0 | pass | 20 / 16 / 16 | 0 / 0 / 0 |  |
| off | rename | 120 | 26.3 | 26.8 | 23.2 / 26.8 / 30.3 | 0.5 | 20.0 | pass | 31 / 40 / 40 | 0 / 0 / 0 |  |
| outline | completion | 120 | 16.1 | 16.1 | 15.8 / 16.5 / 19.5 | 0.4 | 20.0 | pass | 2 / 1 / 1 | 0 / 0 / 0 | 20.9 (6) |
| outline | definition | 120 | 34.1 | 34.1 | 31.4 / 32.2 / 32.7 | -1.9 | 20.0 | pass | 20 / 16 / 6 | 0 / 0 / 0 | 38.5 (6) |
| outline | rename | 120 | 26.3 | 26.8 | 22.6 / 25.7 / 29.6 | -0.6 | 20.0 | pass | 31 / 40 / 20 | 0 / 0 / 0 | 24.5 (6) |
| references | completion | 120 | 16.1 | 16.1 | 15.9 / 31.6 / 47.3 | 15.6 | 20.0 | pass | 2 / 1 / 2 | 0 / 0 / 0 | 81.5 (6) |
| references | definition | 120 | 34.1 | 34.1 | 31.5 / 42.1 / 62.9 | 8.1 | 20.0 | pass | 20 / 16 / 13 | 0 / 0 / 0 | 94.5 (6) |
| references | rename | 120 | 26.3 | 26.8 | 14.8 / 18.0 / 28.2 | -8.3 | 20.0 | pass | 31 / 40 / 26 | 0 / 0 / 0 | 25.5 (6) |
| symbols | completion | 120 | 16.1 | 16.1 | 15.9 / 16.4 / 32.0 | 0.3 | 20.0 | pass | 2 / 1 / 2 | 0 / 0 / 0 | 31.8 (6) |
| symbols | definition | 120 | 34.1 | 34.1 | 31.4 / 32.5 / 47.6 | -1.6 | 20.0 | pass | 20 / 16 / 13 | 0 / 0 / 0 | 57.5 (6) |
| symbols | rename | 120 | 26.3 | 26.8 | 14.4 / 17.0 / 18.8 | -9.3 | 20.0 | pass | 31 / 40 / 22 | 0 / 0 / 0 | 21.2 (6) |

- fixed slice, candidate: 53,976, over 2 ms 2, over 8 ms 0, longest 4.4 ms
- fixed slice, M7: 16,046, over 2 ms 1, over 8 ms 0, longest 2.0 ms
- graph ticks, candidate: 465,441, over 2 ms 3, over 8 ms 1, longest 9.2 ms
- The limit of 8 ms for a graph tick is exceeded

Rows not passing: 28

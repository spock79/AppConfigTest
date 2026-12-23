# AppConfig PoC results

## Deployment notes
- `us-east-1e` does not offer `t3` instances. The ASGs now use only subnets in
  zones that offer both instance types.

## Test 1: clean boot (2026-12-22, pinned, version 1)
Passed on all four instances. Each showed `greeting=hello`, `timeout=30` (base)
and `logLevel=debug` (AppConfig), with label `r-001`.

| Instance | Launched (UTC) | Fetch finished (UTC) | Launch to fetch |
|---|---|---|---|
| linux-blue | 21:30:17 | 21:30:30 | 13 s |
| linux-green | 21:33:59 | 21:34:14 | 15 s |
| windows-blue | 21:30:16 | 21:35:36 | 5 min 20 s |
| windows-green | 21:30:15 | 21:35:53 | 5 min 38 s |

Linux fetch script run time from the cloud-init log: about 1 s (timestamps have
one-second resolution). The Windows script run time is not yet recorded. The
Windows figures include installing Python and the service wrapper during user
data.

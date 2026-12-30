# dig_watch.sh

## Description
Runs the same `dig` query against up to four DNS servers in parallel and shows the results side by side in a split terminal view.  
Example: *Compares how 9.9.9.9 and 1.1.1.1 answer for `example.com` during a live demo.*

---

## Usage
The script takes no arguments and prompts for all values:
```bash
chmod +x dig_watch.sh
./dig_watch.sh
```

| Prompt | Default | Accepted values |
|---|---|---|
| FQDN to query | `example.com` | Domain name |
| Record type | `A` | `A`, `AAAA`, `CNAME`, `MX`, `NS`, `TXT`, `SOA`, `PTR`, `SRV`, `CAA`, `DS`, `DNSKEY`, `NAPTR`, `ANY`, `TYPEnnn` |
| Number of servers | `2` | 1 to 4 |
| Each server | `9.9.9.9` and `1.1.1.1` (only with 2 servers) | Server name, IPv4 or IPv6 address |

Press `q` to quit.

Example screen:
```
$ dig @<server> example.com A +tries=1 +time=1 +noall +comments
--------------------------------------------------------------------------------
dns9.quad9.net                         |one.one.one.one
v4 9.9.9.9 *                           |v4 1.1.1.1 *
v6 2620:fe::9                          |v6 2606:4700:4700::1111
--------------------------------------------------------------------------------
2026-12-30 10:34:59 NOERROR            |2026-12-30 10:34:59 NOERROR
2026-12-30 10:35:00 NOERROR            |2026-12-30 10:35:00 TIMEOUT
```

---

## Requirements
- Bash 3.2+ (the version shipped with macOS)
- External tools:
  - `dig`
  - `tput` and `stty`
- A terminal with ANSI escape sequence support, such as Terminal.app or iTerm2
- Vendor-specific dependencies: none

---

## Input / Output
- **Input:** Interactive prompts for FQDN, record type, number of servers and the servers themselves.
- **Output:** Live view on screen with one column per server, showing timestamp and response code (`NOERROR`, `NXDOMAIN`, `TIMEOUT`, etc.). No log or report files are written.

---

## Notes
- Every server must answer a test query (`. NS`) before monitoring starts. Any DNS reply counts, including `REFUSED`.
- Each query uses one attempt with a 1 second timeout. A new round starts about 1 second after the slowest server has answered or timed out.
- For a server entered by name, IPv4 is preferred and IPv6 is the fallback. The queried address is marked with `*`.
- Server names and the second address family are looked up through the system resolver and are for display. They may not match for anycast or multi-address servers.
- Only the response code is shown, not the answer records. `NOERROR` can also mean that no record of the requested type exists.
- Terminal width: 1 or 2 servers fit in 80 columns, 3 servers need 86 and 4 need 115.
- `MAX_SERVERS`, `INTERVAL` and `DIG_OPTS` can be changed at the top of the script.

---

## License
This script is covered under the repository’s main [MIT License](../../LICENSE).

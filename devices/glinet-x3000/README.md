# GL.iNet X3000 router (`root@192.168.8.1`)

GL.iNet firmware on OpenWrt 21.02. It isn't managed by Nix: changes are made
over SSH with `uci` and recorded here so they can be re-applied after a reset
or firmware upgrade.

## Backup

```sh
devices/glinet-x3000/backup.sh        # then review git diff and commit
```

| Path | Content |
|---|---|
| `secret/sysupgrade-backup.tar.gz.sops` | `sysupgrade -b` archive, the same as "Backup" in the GL.iNet web UI: all of `/etc/config`, `/etc/shadow`, dropbear and Tailscale keys, AdGuard, Samba, crontabs, everything in `/etc/sysupgrade.conf`. Encrypted with sops |
| `packages.txt` | `opkg list-installed`: every installed package with version |
| `packages-user.txt` | packages not in the firmware image (`/rom`). A firmware upgrade or reset removes them, and the archive doesn't reinstall them |

**The repo is public on GitHub.** The archive is encrypted for the `alex` age
key only (rule `^devices/[^/]+/secret/` in `.sops.yaml`); no host key can read
it. The private key is in `~/Library/Application Support/sops/age/keys.txt` on
the Mac. Keep a copy of it somewhere safe, because the backup can't be
decrypted without it.

The archive's bytes differ on every run (timestamps), so `backup.sh` compares
the extracted contents with the committed backup and only re-encrypts when a
file changed. It prints which files changed (names only).

### Look inside

```sh
f=devices/glinet-x3000/secret/sysupgrade-backup.tar.gz.sops
sops decrypt --input-type binary --output-type binary $f | tar -tzvf -                          # list
sops decrypt --input-type binary --output-type binary $f | tar -xzOf - etc/config/wireless      # one file
```

### Restore

Only restore onto the same model with a similar firmware version.

```sh
sops decrypt --input-type binary --output-type binary devices/glinet-x3000/secret/sysupgrade-backup.tar.gz.sops |
  ssh root@192.168.8.1 'cat > /tmp/backup.tar.gz && sysupgrade -r /tmp/backup.tar.gz && reboot'
```

Or decrypt to a file and upload it under System → Backup in the web UI. Then
reinstall the extra packages:

```sh
ssh root@192.168.8.1 "opkg update && opkg install $(tr '\n' ' ' < devices/glinet-x3000/packages-user.txt)"
```

## DNS: own DoH server, Quad9 as fallback

Set up 2026-12-30. All DNS from the LAN goes to `https://dns.szczepan.ski/dns-query`
(AdGuard on `vps-arm`, see `configs/services/adguardhome.nix`). Quad9 DoH is
used only when that server doesn't answer.

```
LAN client ──53/853──> dnsmasq (router)
                         ├─ 1st: 127.0.0.1#5053  https-dns-proxy → https://dns.szczepan.ski/dns-query
                         └─ 2nd: 127.0.0.1#5054  https-dns-proxy → https://dns.quad9.net/dns-query
```

### Pieces

| What | Where | Notes |
|---|---|---|
| DoH proxy for own server | `https-dns-proxy.@https-dns-proxy[0]`, port 5053 | existed before; bootstraps the hostname via `9.9.9.9,1.1.1.1` |
| DoH proxy for Quad9 | `https-dns-proxy.@https-dns-proxy[1]`, port 5054 | **added**; bootstraps via `9.9.9.9,149.112.112.112` |
| Upstream order | `dhcp.@dnsmasq[0].server` | `https-dns-proxy` writes the 5053/5054 entries itself (`update_dnsmasq_config='*'`) |
| Always ask own server first | `dhcp.@dnsmasq[0].strictorder='1'` | **added**; without it dnsmasq picks the fastest upstream, so Quad9 would get some queries even while the own server is up |
| Force LAN DNS through the router | `https-dns-proxy.config.force_dns='1'`, ports `53 853` | existed before; catches clients with hardcoded DNS |

### Re-apply

```sh
ssh root@192.168.8.1 '
uci add https-dns-proxy https-dns-proxy
uci set https-dns-proxy.@https-dns-proxy[-1].resolver_url="https://dns.quad9.net/dns-query"
uci set https-dns-proxy.@https-dns-proxy[-1].bootstrap_dns="9.9.9.9,149.112.112.112"
uci set https-dns-proxy.@https-dns-proxy[-1].listen_addr="127.0.0.1"
uci set https-dns-proxy.@https-dns-proxy[-1].listen_port="5054"
uci set dhcp.@dnsmasq[0].strictorder="1"
uci commit https-dns-proxy && uci commit dhcp
/etc/init.d/https-dns-proxy restart && /etc/init.d/dnsmasq restart'
```

This assumes instance `[0]` (own server on 5053) already exists. Check first with
`uci show https-dns-proxy`, so the Quad9 instance isn't added twice.

### Verify

```sh
ssh root@192.168.8.1 'uci show https-dns-proxy; uci show dhcp.@dnsmasq[0] | grep -E "server|strict"'
ssh root@192.168.8.1 'nslookup example.com 127.0.0.1'
```

Failover test: kill the `https-dns-proxy -r https://dns.szczepan.ski…` process
(`ps | grep https-dns-proxy`, then `kill <pid>`; the router has no `pkill`) and
resolve a few names. The first lookup after the outage times out while dnsmasq
marks the server dead; the following ones resolve through Quad9. Restore with
`/etc/init.d/https-dns-proxy restart`.

### Caveats

- `127.0.0.1#5453` and `/use-application-dns.net/` also appear in the dnsmasq
  server list. They come from GL.iNet's own `doh_backup_server` setting and are
  managed by the firmware. Nothing listens on 5453; left untouched. The
  `use-application-dns.net` entry tells Firefox not to use its built-in DoH.
- Saving DNS settings in the GL.iNet web UI may overwrite these changes.
  Re-check with the verify commands above afterwards.

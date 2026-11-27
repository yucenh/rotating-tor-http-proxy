[![License](https://img.shields.io/github/license/yucenh/rotating-tor-http-proxy)](https://github.com/yucenh/rotating-tor-http-proxy/blob/main/LICENSE)
[![CI](https://img.shields.io/github/actions/workflow/status/yucenh/rotating-tor-http-proxy/ci.yml?label=CI)](https://github.com/yucenh/rotating-tor-http-proxy/actions/workflows/ci.yml)
[![Auto Upgrade](https://img.shields.io/github/actions/workflow/status/yucenh/rotating-tor-http-proxy/auto-upgrade.yml?label=auto-upgrade)](https://github.com/yucenh/rotating-tor-http-proxy/actions/workflows/auto-upgrade.yml)

# rotating-tor-http-proxy

A lightweight, Alpine-based Docker image that exposes a single HTTP/HTTPS proxy endpoint backed by a rotating pool of Tor circuits — useful for privacy-preserving requests and distributed web scraping.

![Screenshot](https://raw.githubusercontent.com/yucenh/rotating-tor-http-proxy/main/images/screenshot_1.gif)

## Architecture

```mermaid
flowchart LR
    Client["Client"] -->|"HTTP / HTTPS (:3128)"| HAProxy["HAProxy (Round-Robin)"]
    HAProxy --> P0["Privoxy #0"] --> T0["Tor #0"] --> TorNet(("Tor Network"))
    HAProxy --> P1["Privoxy #1"] --> T1["Tor #1"] --> TorNet
    HAProxy --> PN["Privoxy #N"] --> TN["Tor #N"] --> TorNet
    Browser["Stats UI"] -.->|"HTTP (:4444)"| HAProxy
```

Behind the scenes, **HAProxy** sits in front of multiple **Privoxy → Tor** pairs and dispatches incoming requests round-robin. Each Tor instance rotates circuits automatically (`NewCircuitPeriod 30`) and receives a `SIGNAL NEWNYM` via its authenticated control port on every rebuild interval.

## Supported Platforms

- `linux/amd64` (`x86_64`)
- `linux/arm64` (`aarch64`)
- `linux/arm/v7` (`armhf`)
- `linux/arm/v6` (`armel`)

## Quick Start

### Docker Run

```shell
docker run --rm -it -p 3128:3128 yucenh/rotating-tor-http-proxy
```

Your HTTP/HTTPS proxy is now available at `http://127.0.0.1:3128`.

### With Custom Settings & HAProxy Stats

```shell
docker run --rm -it \
  -p 3128:3128 \
  -p 4444:4444 \
  -e TOR_INSTANCES=5 \
  -e TOR_REBUILD_INTERVAL=3600 \
  yucenh/rotating-tor-http-proxy
```

When port `4444` is published, the HAProxy statistics dashboard is available at `http://127.0.0.1:4444`. See the [HAProxy official guide](https://www.haproxy.com/blog/exploring-the-haproxy-stats-page/) for details on interpreting the metrics.

### Docker Compose

```shell
docker compose up -d
```

See [`docker-compose.yml`](./docker-compose.yml) to customize ports or environment variables.

### Building from Source

```shell
docker build -t rotating-tor-http-proxy .
docker run --rm -it -p 3128:3128 -p 4444:4444 rotating-tor-http-proxy
```

## Configuration

| Environment Variable | Default | Valid Range / Notes |
| --- | --- | --- |
| `TOR_INSTANCES` | `10` | Integer `1`–`40`. Number of concurrent Tor + Privoxy pairs. |
| `TOR_REBUILD_INTERVAL` | `1800` | Integer `>= 600` (seconds). Interval to send `SIGNAL NEWNYM` to all Tor instances. |
| `TOR_START_STAGGER` | `0` | Integer `0`–`30` (seconds). Delay between launching each Tor instance (set to `1`–`2` on Raspberry Pi to smooth startup CPU spikes). |
| `IP_CHECK_URL` | `https://checkip.amazonaws.com` | URL queried through each proxy after circuit rebuild to log exit IPs. Set to empty (`""`) to disable. |

## Running on Raspberry Pi

This image is tuned for ARM / Raspberry Pi (`AvoidDiskWrites 1`, `HardwareAccel 1`, rolling circuit rebuilds, and smart bootstrap polling). To minimize SD card wear and memory usage on a Pi, mount Tor/Privoxy runtime directories on `tmpfs` and use 3–5 instances:

```shell
docker run --rm -it \
  -p 3128:3128 \
  -p 4444:4444 \
  -e TOR_INSTANCES=5 \
  -e TOR_START_STAGGER=1 \
  --tmpfs /var/local/tor:size=128m \
  --tmpfs /var/local/privoxy:size=16m \
  yucenh/rotating-tor-http-proxy
```

Or build and start directly on your Raspberry Pi with Docker Compose (which already includes `tmpfs` mounts and RPi-friendly defaults):

```shell
git clone https://github.com/yucenh/rotating-tor-http-proxy.git
cd rotating-tor-http-proxy
docker compose up -d --build
docker compose logs -f
```

## Verify the Proxy

Run a quick loop to observe rotating exit IPs:

```shell
while :; do curl -fsSx http://127.0.0.1:3128 https://ifconfig.io; echo ""; sleep 2; done
```

## Credits

This project is built upon and inspired by:

- [zhaow-de/rotating-tor-http-proxy](https://github.com/zhaow-de/rotating-tor-http-proxy) — original upstream repository.
- [y4ns0l0/docker-multi-tor](https://github.com/y4ns0l0/docker-multi-tor) — multi-instance Privoxy/Tor setup.
- [mattes/rotating-proxy](https://github.com/mattes/rotating-proxy) — early rotating Tor HTTP proxy concept (based on Ubuntu 14.04, Ruby, and the now-unmaintained [Polipo](https://www.irif.fr/~jch/software/polipo/)).

## Bill of Materials

<!--- Do not manually modify anything below this line! --->
<!--- BOM-starts --->
- alpine-3.20.3
- bash-5.2.26
- curl-8.11.0
- haproxy-2.8.11
- privoxy-3.0.34
- sed-4.9
- tor-0.4.8.13
<!--- BOM-ends. Document ends here too --->

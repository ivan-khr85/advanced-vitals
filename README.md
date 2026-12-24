<img src="icon/AppIcon.svg" width="112" alt="">

# Advanced Vitals

See how your Mac is doing, and let Home Assistant, Prometheus or your own script see it too. Advanced Vitals is a macOS menu bar app that shows the processor, memory, power in watts, free space, battery and how worn out every SSD is, external ones included.

```sh
brew install ivan-khr85/tap/advanced-vitals
```

For Apple silicon and macOS 26 or later. [Other ways to install](#install)

<img src="docs/menu.png" width="347" alt="The menu: processor, memory, power, free space, SSD wear and who may read the numbers">

I have a few Macs at home, one of them without a monitor, and I wanted their load and the wear of their SSDs in Home Assistant. The app works without Home Assistant just as well: other tools read the same numbers over a small HTTP API, or you only look at the menu.

Nothing runs in the background. The app measures when you open the menu or when somebody asks.

## SSD wear

An SSD keeps count of the part of its promised endurance that is used up. macOS gives this number to apps but shows it nowhere. Point at an SSD in the menu for the rest: data written and read, spare blocks, hours, errors and whether the drive itself reports a problem.

100% doesn't mean that the SSD is dead, only that it has done what the manufacturer promised. The app asks each SSD every 12 hours at most.

External SSDs work if macOS can read their health. My two Samsung T7 Shield do over USB on macOS 27.3. An SSD that doesn't answer isn't in the list. SD cards and hard disks don't have this number.

## Use the numbers

They stay in the menu until you choose otherwise under Share the Numbers:

1. Choose With Apps on This Mac or With Devices on the Local Network.
2. Choose Copy a New Token and give the token to the program that should read the numbers.
3. The address is in the menu too, for example `http://mac-mini.local:48257`.

### Home Assistant

Copy Configuration for Home Assistant copies the whole configuration for this Mac: load, memory, power, every disk and SSD, battery, network and when the Mac started. Put it into `configuration.yaml`, the token into `secrets.yaml`, and restart Home Assistant. One request every 10 seconds feeds all the sensors. I use it with Home Assistant 2026.12.

The address ends in `.local`. If your Home Assistant can't find such names, put the IP address of the Mac there.

The app never sends anything by itself, so it doesn't matter to the Mac whether Home Assistant is running. The other way round, the sensors are unavailable while the Mac sleeps or is away, and Home Assistant writes an error into its log every time it asks in vain. This keeps the log clean:

```yaml
logger:
  filters:
    homeassistant.components.rest.data:
      - 'fetching data: http://\S+:48257/'
```

An automation that warns you about a worn out SSD:

```yaml
automation:
  - alias: SSD is almost worn out
    triggers:
      - trigger: numeric_state
        entity_id: sensor.mac_mini_macintosh_hd_ssd_wear
        above: 90
    actions:
      - action: notify.notify
        data:
          message: "The SSD of the Mac mini has used {{ trigger.to_state.state }}% of its life."
```

### Prometheus and Grafana

```yaml
scrape_configs:
  - job_name: macs
    scrape_interval: 1m
    authorization:
      credentials_file: /etc/prometheus/advanced-vitals-token
    static_configs:
      - targets: ["192.168.1.20:48257"]
```

Prometheus doesn't find `.local` names, so give it the IP address of the Mac and let your router keep that address.

The metrics start with `mac_`, for example `mac_ssd_wear_ratio` and `mac_cpu_seconds_total`. The processor load in percent:

```
100 * (1 - sum by (instance) (rate(mac_cpu_seconds_total{mode="idle"}[5m])) / sum by (instance) (rate(mac_cpu_seconds_total[5m])))
```

Tested with Prometheus 3.17.

### Scripts and other programs

Everything that can send a request with a header can read the numbers: Node-RED, a dashboard like Homepage, a Shortcut on the iPhone, `curl`.

```sh
curl -H "Authorization: Bearer $TOKEN" http://mac-mini.local:48257/v1/vitals
```

If a program knows only a name and a password, use any name and the token as the password.

On the Mac itself you need neither the network nor the token:

```sh
alias vitals='"/Applications/Advanced Vitals.app/Contents/MacOS/AdvancedVitals"'
vitals --json | jq '.ssds[] | {name, wear}'
vitals --help
```

## API

| Request | Answer |
| --- | --- |
| `GET /v1/vitals` | everything as JSON |
| `GET /metrics` | the same for Prometheus |
| `GET /health` | `ok`, without the token |

<details>
<summary>An answer of <code>/v1/vitals</code></summary>

```json
{
  "app": "0.2.0",
  "battery": {
    "charge": 80,
    "charger": {
      "id": "3b0c44aa",
      "name": "96W USB-C Power Adapter",
      "watts": 94
    },
    "cycles": 180,
    "health": 89,
    "isCharging": false,
    "isPluggedIn": true
  },
  "graphics": {
    "usage": 7
  },
  "mac": {
    "chip": "Apple M1 Pro",
    "cores": 10,
    "macOS": "27.2.1",
    "model": "MacBookPro18,3",
    "startedAt": "2026-12-21T14:22:38Z"
  },
  "memory": {
    "pressure": "normal",
    "size": 17179869184,
    "swapUsed": 2521628672,
    "usage": 68.3,
    "used": 11737858048
  },
  "network": {
    "bytesReceived": 39610470674,
    "bytesSent": 17647986895,
    "receivedPerSecond": 4200775,
    "sentPerSecond": 236876
  },
  "power": {
    "incoming": 29.1,
    "watts": 27.7
  },
  "processor": {
    "load": [
      3.56,
      4.09,
      14.6
    ],
    "period": 10,
    "thermalState": "nominal",
    "usage": 42.9
  },
  "ssds": [
    {
      "bytesRead": 215502920192000,
      "bytesWritten": 89663205376000,
      "isHealthy": true,
      "isInternal": true,
      "mediaErrors": 0,
      "model": "APPLE SSD AP1024R",
      "name": "Macintosh HD",
      "powerCycles": 308,
      "powerOnHours": 5405,
      "spare": 100,
      "spareThreshold": 99,
      "unsafeShutdowns": 18,
      "wear": 4
    }
  ],
  "time": "2026-12-22T20:36:19Z",
  "volumes": [
    {
      "free": 192108826624,
      "isStartupDisk": true,
      "name": "Macintosh HD",
      "size": 994662584320,
      "usage": 80.7
    }
  ]
}
```

</details>

- Sizes are in bytes, everything called `usage`, `wear`, `spare`, `charge` or `health` is in percent.
- `processor.usage` and the network speeds are averages since the numbers you got before, so nothing is lost between two requests. The first request takes a second longer, and `processor.period` says how long the average is.
- A busy Mac measures less often. After a reading above 50% of the processor the app repeats that answer for 7 seconds, above 80% for 12 seconds, and `time` says when it was measured. Only `power` is new every time, because reading it costs next to nothing. A program that asks every 5 seconds gets new numbers every 5, 10 or 15 seconds. `/metrics` is measured every time.
- `power.watts` is what the whole Mac uses at that moment, as the Mac measures it itself. `power.incoming` is what comes in from the power supply, with what charges the battery, and 0 on battery. What the power supply loses on the way from the socket isn't in either.
- `battery.charger` is missing on battery. Its `id` tells one charger from another, for example the one at your desk, and is made from the serial number without giving it away.
- `battery` is missing on a Mac without a battery.
- New versions can add fields to `/v1`, but they don't rename or remove any.

## Security

- The app opens no port until you share the numbers, and it never connects to anything itself. No statistics, no updates in the background.
- The numbers need the token, and the app answers only devices on your network or VPN, even if your Mac has a public address. It keeps a fingerprint of the token, not the token.
- The answers have no serial numbers and no names of people, computers or networks. The names of your disks are in them.
- The API can only answer questions. Nothing on the Mac can be changed over it.
- It is plain HTTP, so somebody who can listen in on your network can also read the token and then the numbers. In a network you don't trust, share only with apps on this Mac and put a proxy with HTTPS or a VPN in front.

## Install

You need a Mac with Apple silicon and macOS 26 or later.

With [Homebrew](https://brew.sh), run `brew install ivan-khr85/tap/advanced-vitals` and open Advanced Vitals from Applications.

Or download the dmg from the [latest release](https://github.com/ivan-khr85/advanced-vitals/releases/latest), open it, drag Advanced Vitals to Applications and open it from there. From then on it opens when you log in; Open at Login in the menu turns that off. I use it on macOS 27.2 and 27.3 and haven't tried it on macOS 26.

Or build it yourself with Apple's Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/ivan-khr85/advanced-vitals.git
cd advanced-vitals
make install
```

To remove it, turn off Open at Login, quit the app and delete it from `/Applications`, or run `brew uninstall --zap advanced-vitals` if you installed it with Homebrew.

On my three Macs the app takes 12 to 22 MB of memory. Asked every 5 seconds, it needs about 3 minutes of processor time a day (160 to 215 seconds, measured over ten hours), which is 0.2% of one core.

## Without a screen

The settings of the menu for a Mac that you reach over SSH:

```sh
defaults write io.github.ivan-khr85.advanced-vitals sharing network
"/Applications/Advanced Vitals.app/Contents/MacOS/AdvancedVitals" --new-token
```

| Key | Values | Default |
| --- | --- | --- |
| `sharing` | `off`, `mac`, `network` | `off` |
| `port` | a number | `48257` |
| `openAtLogin` | `-bool true`, `-bool false` | `true` |

## Similar projects

- [macmon](https://github.com/vladkens/macmon) runs in Terminal, shows the power of every part of the chip and temperatures, and has an HTTP server.
- [Stats](https://github.com/exelban/stats) shows much more in the menu bar.
- [node_exporter](https://github.com/prometheus/node_exporter) is the usual choice for servers with Prometheus.
- [smartmontools](https://www.smartmontools.org) reads everything an SSD says about itself.

## License

[MIT](LICENSE)

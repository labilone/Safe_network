# tryggt-natverk

**Tailscale + Pi-hole in one script.** Ad, tracker, scam and malware blocking
that follows your phones and laptops everywhere: at home, on 4G and on sketchy
café Wi-Fi.

Built so that anyone can set up a safe network for themselves or their family
(it was made to protect a father-in-law's phone after a scareware incident).

*"Tryggt nätverk" is Swedish for "safe network".*

Made by [@labilone](https://github.com/labilone).

---

## What it does

- Installs **Tailscale** and joins the device to your tailnet.
- Installs **Pi-hole** without any setup dialogs.
- Adds two strong blocklists from **[HaGeZi](https://github.com/hagezi/dns-blocklists)**:
  - **Pro**: ads, tracking, fake shops, pop-up ads
  - **TIF** (Threat Intelligence Feeds): malware, phishing, scareware
- Uses **Quad9** as upstream DNS, which blocks malicious domains on its own too.
- With a Tailscale API token, it also:
  - sets the Pi-hole as DNS for your **whole tailnet**, with an optional fallback DNS
  - turns on MagicDNS
  - **disables key expiry** for the device, so it never gets logged out
- Optionally makes the device an **exit node**.

Result: about 1.4 million blocked domains on every device running Tailscale.

## Two versions

| | `pi-version/` | `docker-version/` |
|---|---|---|
| Good for | Raspberry Pi, old PC, VPS | A server already running Docker |
| Needs | Raspberry Pi OS, Debian or Ubuntu | Docker + Docker Compose v2 |
| Pi-hole reachable from | Tailscale **and** local network | Tailscale only (configurable) |
| Remove | Uninstall packages | `docker compose down` |

---

## Quick start (Raspberry Pi)

### 1. Prepare the SD card

Use **[Raspberry Pi Imager](https://www.raspberrypi.com/software/)**. Choose
**Raspberry Pi OS Lite**. When asked about OS customisation, click
**Edit settings**:

- **Hostname**: e.g. `pihole`
- **Username and password**: there is no default `pi`/`raspberry` user anymore
- **Wi-Fi**: name, password, and **Wireless LAN country** (Wi-Fi stays off without it)
- **Services tab**: **enable SSH**

> Older Pis (Pi 3B and earlier, Zero) only support **2.4 GHz** Wi-Fi.
> An Ethernet cable is the most reliable choice for a Pi-hole.

### 2. Create your Tailscale keys

At **https://login.tailscale.com/admin/settings/keys**:

1. **Generate auth key**: Reusable **off**, **Ephemeral off** (important!), Tags off.
2. **Generate access token** (API key): optional, but recommended.

Copy them right away. They are only shown once.

### 3. Run the script

SSH into the Pi (find its IP in your router's device list):

```bash
ssh youruser@192.168.1.50
```

Then, **on the Pi**:

```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/labilone/Safe_network.git
cd Safe_network/pi-version
sudo ./install.sh
```

The script asks for everything it needs. Secrets are not shown while you type
or paste them (right-click pastes in Windows Terminal). Takes about 10–15
minutes on a Pi 3.

Prefer no questions? Copy `config.env.example` to `config.env`, fill it in, run
the same command, and **delete `config.env` afterwards**.

### 4. Finish in the Tailscale admin console

1. **[DNS page](https://login.tailscale.com/admin/dns)**: turn on **Override DNS servers**.
2. **Exit node** (if you chose it): **Machines** → ⋯ → **Edit route settings** →
   approve **Use as exit node**.

The script prints exactly what's left when it finishes.

### 5. Install Tailscale on the phones

1. Install the **Tailscale** app and log in with the same account.
2. Turn on **always-on**:
   - **Android**: Settings → Network → VPN → Tailscale → *Always-on VPN*
   - **iPhone**: Tailscale app settings → *VPN On Demand*

That's it. Protection follows the phone everywhere.

## Quick start (Docker)

```bash
git clone https://github.com/labilone/Safe_network.git
cd Safe_network/docker-version
./setup.sh
```

---

## Setting it up for family

This is what the project was built for. The recommended setup:

1. **Create a shared account for them**, e.g. a new Gmail like
   `family.network@gmail.com`. Log in to Tailscale with it. This creates a
   **separate tailnet**, so your own network is not affected. Add your own
   phone number as recovery on the Gmail and store the password in a password
   manager.
2. **Run the script with keys from *their* tailnet.** Answer **no** to the
   exit node and **9.9.9.9** for the fallback DNS. With the fallback, their
   internet keeps working even if the Pi dies.
3. **Share the Pi to your own tailnet** so you can maintain it remotely without
   switching accounts: in their admin console, **Machines** → ⋯ → **Share**.
   Open the link while logged in to **your** tailnet, preferably in a private
   browser window. The Pi then shows up among your own devices with the same IP.
4. **Install Tailscale on their phones** and log in with the shared account.
   Turn on always-on. Tell them to never log out and to call you instead of
   pressing buttons.
5. **Before moving the Pi to their house**, either plan to use an Ethernet
   cable or add their Wi-Fi first with `sudo nmtui`. Shut it down properly
   with `sudo poweroff`.

> ⚠️ **Testing on your own tailnet?** Leave the API token **empty**. The token
> changes DNS for **every device** in the tailnet it belongs to.

### Tip: SSH shortcut

Put this in `~/.ssh/config` (on Windows: `C:\Users\<you>\.ssh\config`):

```
Host family
    HostName 100.x.y.z
    User youruser
```

Then `ssh family` works from anywhere.

---

## Testing

From any device in (or shared into) the tailnet:

```bash
nslookup doubleclick.net 100.x.y.z   # should return 0.0.0.0 (blocked)
nslookup google.com 100.x.y.z        # should return a normal address
```

The real test: a phone with Tailscale on, **Wi-Fi off**. Browse a bit, check
**Query Log** in the Pi-hole web interface, and try an ad-block test page such as
`d3ward.github.io/toolz/adblock`.

## Power outages and reliability

- **Everything comes back by itself.** Tailscale, Pi-hole, Wi-Fi and SSH all
  start on boot, with the same Tailscale IP.
- **While the Pi is down**, the fallback DNS (Quad9) keeps the internet working
  and still blocks known malicious domains. Ads come back temporarily.
- **SD cards can corrupt** on sudden power loss. Boot from a USB SSD if you can,
  keep a spare card, and back up via **Settings → Teleporter** in Pi-hole.
- A small **UPS** solves most of it.

## Maintenance (once a month is plenty)

```bash
sudo apt update && sudo apt full-upgrade -y
sudo pihole -up
```

Or enable automatic security updates once:

```bash
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure -plow unattended-upgrades
```

**A site or app stopped working?** Pi-hole → **Query Log** → find the blocked
domain → **Allow**.

## Using the blocklists on your own Pi-hole

Add these under **Lists**, then **Tools → Update Gravity**:

```
https://hagezi-mirror.dnsbunker.org/adblock/pro.txt
https://hagezi-mirror.dnsbunker.org/adblock/tif.txt
```

`hagezi-mirror.dnsbunker.org` is HaGeZi's build mirror and is updated with every
build. The `adblock/` format is for Pi-hole v6 and later.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `Could not resolve hostname pihole.local` | Windows often can't resolve `.local`. Use the IP from your router's device list (or the Fing app). |
| Pi isn't in the router's device list | No network. Plug in Ethernet, or log in on a screen and run `ip a`. `NO-CARRIER` means no cable; `wlan0 ... DOWN` means Wi-Fi isn't set up. Fix with `sudo rfkill unblock wifi` and `sudo raspi-config` → Localisation → WLAN Country, then System Options → Wireless LAN. |
| `Connection refused` on SSH | SSH is off. On the Pi: `sudo systemctl enable --now ssh` |
| Commands fail with "not recognized" on Windows | You're running Pi commands on your PC. If the prompt says `PS C:\...` you're on Windows; `user@raspberrypi` means you're on the Pi. |
| `scp` just made a weird file | You forgot the colon: `scp file.zip user@ip:~` |
| Blocklist `Status: Not found` | Old URL. Use the `hagezi-mirror.dnsbunker.org/adblock/...` URLs above. |
| Exit node "misconfigured" | IP forwarding is off on that machine. The script handles this for the Pi; for other machines see [Tailscale's exit node docs](https://tailscale.com/kb/1103/exit-nodes). |
| Device logged out after ~180 days | Key expiry. Machines → ⋯ → **Disable key expiry**. The script does this when you give it an API token. |

## Security notes

- **Keys are secrets.** `config.env` and `.env` are in `.gitignore`. Never
  commit them, and delete `config.env` after installing.
- Pi-hole listens on all interfaces (required for Tailscale). That's fine
  behind a home router. **On a VPS with a public IP**, block port 53 from the
  outside: `sudo ufw deny 53 && sudo ufw allow in on tailscale0`.
- Disabling key expiry is right for an always-on server, not for personal devices.
  Review **Machines** now and then and remove devices you no longer use.

## Credits

- [Tailscale](https://tailscale.com)
- [Pi-hole](https://pi-hole.net)
- [HaGeZi DNS blocklists](https://github.com/hagezi/dns-blocklists)
- [Quad9](https://quad9.net)

## License

[MIT](LICENSE) © [@labilone](https://github.com/labilone)

# Tutorial: a private network for your machines — an SSH tunnel, WireGuard, OpenVPN, and a model behind them

*Every command on this page was run, on 2026-11-27, between three virtual machines. Where a step
failed first, the failure is told.*

**Who this is for:** self-learners who have two or three machines (a desk computer, a machine
with a graphics card, a small board) and want them to talk to each other without the network in
between reading along. Someone who administers networks for a living should read the WireGuard
and OpenVPN manuals instead. **What you can do after reading it:** build a tunnel with SSH, a
private network with WireGuard and one with OpenVPN, prove with a packet capture what each of
them hides, and run jichi on one machine against a model on another. **What you need first:** a
shell, and administrator rights on the machines (not for the SSH part). No knowledge of networks
is assumed; section 2 gives the six ideas you need.

Which machines to connect, and why, is the subject of
[`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md). What an agent can do once it is inside such a
network is in [`AGENT_SECURITY.md`](AGENT_SECURITY.md).

## 0. What was used

| Thing | Value |
|---|---|
| Machines | three virtual machines, Debian 12, kernel 6.1 |
| Names | `desk` (where you sit), `hub` (always on), `lab` (has the model) |
| The network between them | one shared segment, `198.51.100.0/24` |
| `desk`, `hub`, `lab` on it | `198.51.100.1`, `198.51.100.2`, `198.51.100.3` |
| WireGuard | `wireguard-tools` 1.0.20210914, network `10.44.0.0/24` |
| OpenVPN | 2.6.14, network `10.55.0.0/24` |
| jichi | built in `desk` from master `ad7a0d10f` |
| The model | `prism-ml/bonsai-27b` in LM Studio, a local model, no price |

The lab's user was called `learner`. This page writes `you` wherever that name appeared, in
commands and in output.

`198.51.100.0/24` is an address range reserved for documentation. Your machines have other
addresses: read them with `ip -br addr`. The appendix shows how to build the same three machines
on one computer, without administrator rights on that computer.

Install the tools once, on each machine:

```sh
sudo apt-get update
sudo apt-get install -y wireguard-tools openvpn tcpdump nftables curl python3
```

## 1. The problem: the network in between can read

`lab` has a note, and serves it to the network:

```sh
# on lab
mkdir -p ~/notes && echo "the harvest is on thursday" > ~/notes/note.txt
cd ~/notes && python3 -m http.server 8080 --bind 198.51.100.3
```

`desk` reads it:

```sh
# on desk
curl -s http://198.51.100.3:8080/note.txt
```

```
the harvest is on thursday
```

`hub` is a third machine. It is not part of this conversation. It listens on the same network:

```sh
# on hub, before desk asks
sudo tcpdump -i ens4 -A -n tcp port 8080
```

Among what `tcpdump` printed on `hub`:

```
..>{....the harvest is on thursday
```

That is the whole problem. On a shared network (a wireless network, a network in a student
residence, a switch someone else configures, the Internet), what you send is carried by machines
that are not yours. Unless you encrypt it, they can read it and change it.

**An honest limit of this demonstration.** The three virtual machines share one segment that
hands every packet to every machine, like an old network hub or an open wireless network. On a
modern switch, `hub` would not see this packet without further effort. The people who run the
switch would.

## 2. Six ideas you need

1. **An interface and its address.** A machine has one or more network interfaces: `lo` (itself),
   `ens4` (a cable or its virtual stand-in), later `wg0` and `tun0` (tunnels). Each has an
   address. `ip -br addr` lists them.
2. **Binding.** A program that serves something chooses the address it listens on. Bound to
   `127.0.0.1`, only programs on the same machine reach it. Bound to `198.51.100.3`, everyone on
   that network does. Bound to `0.0.0.0`, everyone on every network the machine is on does.
   `ss -ltn` shows what listens where. **Most accidents with model servers are a wrong bind.**
3. **The wire.** Everything between two machines that carries their packets. You do not control
   it. `tcpdump` shows what is on it.
4. **A tunnel.** Two machines agree on keys, and from then on wrap each packet in an encrypted
   one. The wire carries the wrapping. A tunnel shows up on each machine as one more interface
   with its own addresses.
5. **A key pair.** A private key that never leaves the machine it was made on, and a public key
   that you may show to anyone. A machine proves who it is with the private key. The others check
   with the public one. **Whoever has a copy of a private key is that machine.**
6. **A firewall.** A list of rules in the kernel that says which packets are accepted, by
   interface, port and address. It is the second lock: the first is the bind.

## 3. An SSH tunnel: one service, no administrator rights

If you can log in to a machine with `ssh`, you already have an encrypted connection to it. SSH
can carry one more connection inside it.

**Step 1.** On `lab`, stop the server (Ctrl-C) and start it bound to the machine itself:

```sh
# on lab
cd ~/notes && python3 -m http.server 8080 --bind 127.0.0.1
```

**Step 2.** Check that the network no longer reaches it:

```sh
# on desk
curl -s -m 5 http://198.51.100.3:8080/note.txt; echo "curl exit $?"
```

```
curl exit 7
```

Exit 7 is "could not connect". That is the result you want here.

**Step 3.** Make a key pair on `desk`, if you have none, and give `lab` the public half:

```sh
# on desk
ssh-keygen -t ed25519
cat ~/.ssh/id_ed25519.pub
```

```sh
# on lab: append that one line to the list of keys that may log in
cat >> ~/.ssh/authorized_keys
```

Paste the line, press Enter, then Ctrl-D. (`ssh-copy-id you@198.51.100.3` on `desk` does the
same where `lab` accepts a password. It was not run here: these machines accept keys only.)

**Step 4.** Open the tunnel, and read the note through it:

```sh
# on desk
ssh -f -N -L 8080:127.0.0.1:8080 you@198.51.100.3
curl -s -m 5 http://127.0.0.1:8080/note.txt; echo "curl exit $?"
```

```
the harvest is on thursday
curl exit 0
```

Read `-L 8080:127.0.0.1:8080` as: "listen on my port 8080, and whatever arrives, hand it to
`127.0.0.1:8080` as seen from the far machine". `-N` runs no command there. `-f` puts `ssh` into
the background once it is connected.

**Step 5.** The check that matters: what did the wire carry? With `tcpdump -i ens4 -A -n host
198.51.100.3` running on `hub` during step 4:

| Looked for on the wire | Found |
|---|---|
| lines with the sentence | 0 |
| packets from `desk` to port 22 of `lab` | 22 |

`hub` sees that `desk` talks to `lab` with SSH, when, and how much. It does not see what.

**Close the tunnel** with `pkill -f "ssh -f -N"` on `desk`, in a command of its own
(section 9, mistake 1, says why).

**The other direction** is `-R`: "listen on the far machine's port, and hand what arrives to a
port on my side". jichi's rigs use it to give a guest machine a model that runs on the
workstation: `ssh -R 1234:127.0.0.1:1234 guest`. Section 6 uses it.

**What an SSH tunnel is good for, and what not:**

- Good: one service, two machines, no rights needed beyond a login. The service stays bound to
  `127.0.0.1` on both ends, which is the safest bind there is.
- Not good: many services, or many machines. Each needs its own `-L`. A tunnel ends when the
  connection drops, and nothing restarts it unless you arrange that.

## 4. WireGuard: a private network between your machines

WireGuard gives each machine one more interface, `wg0`, with an address in a network that only
your machines are in. Here: `hub` is `10.44.0.1`, `desk` is `10.44.0.2`, `lab` is `10.44.0.3`.
`hub` is the meeting point: it has an address the others can always reach.

### Step 1. A key pair on each machine

```sh
# on desk, on hub and on lab
sudo sh -c 'umask 077; cd /etc/wireguard && wg genkey | tee private.key | wg pubkey > public.key'
sudo cat /etc/wireguard/public.key
```

`umask 077` makes the files readable by their owner only. Check it:
`sudo stat -c '%a %n' /etc/wireguard/private.key` printed `600 /etc/wireguard/private.key` on all
three.

Write the three public keys down. They are not secrets. **Never copy a private key to another
machine.** If a machine is lost, you remove its public key from the others, and that is all.

### Step 2. The configuration

On `hub`, the file `/etc/wireguard/wg0.conf`:

```ini
[Interface]
Address = 10.44.0.1/24
ListenPort = 51820
PostUp = wg set %i private-key /etc/wireguard/private.key

[Peer]
# desk
PublicKey = <the public key of desk>
AllowedIPs = 10.44.0.2/32

[Peer]
# lab
PublicKey = <the public key of lab>
AllowedIPs = 10.44.0.3/32
```

On `desk` (on `lab` the same with `10.44.0.3`):

```ini
[Interface]
Address = 10.44.0.2/24
PostUp = wg set %i private-key /etc/wireguard/private.key

[Peer]
# hub
PublicKey = <the public key of hub>
Endpoint = 198.51.100.2:51820
AllowedIPs = 10.44.0.0/24
PersistentKeepalive = 25
```

Three lines carry the design:

- **`PostUp = wg set %i private-key …`** reads the private key from its own file. Most guides put
  the key into this file as `PrivateKey = …`. Kept apart, the configuration holds no secret, and
  you can show it, compare it and keep it in a repository.
- **`AllowedIPs`** has two jobs. Outgoing: "packets for these addresses go to this peer".
  Incoming: "from this peer I accept only packets with these source addresses". On `hub`,
  `10.44.0.2/32` for `desk` means `desk` cannot pretend to be `lab`.
- **`Endpoint`** is where to find the peer on the ordinary network. `hub` needs none: it learns
  where `desk` and `lab` are when they call.

Create the file with `sudo sh -c 'umask 077; cat > /etc/wireguard/wg0.conf'`: paste the text,
then Ctrl-D. The `umask` makes it readable by root only.

### Step 3. Up, and the first check

```sh
# on hub first, then desk and lab
sudo wg-quick up wg0
```

```
[#] ip link add wg0 type wireguard
[#] wg setconf wg0 /dev/fd/63
[#] ip -4 address add 10.44.0.2/24 dev wg0
[#] ip link set mtu 1420 up dev wg0
[#] wg set wg0 private-key /etc/wireguard/private.key
```

`wg-quick` prints each command it runs. That is worth reading once: there is no hidden part.

```sh
# on desk
ping -c 2 10.44.0.1
```

```
2 packets transmitted, 2 received, 0% packet loss, time 1012ms
```

```sh
# on hub
sudo wg show
```

For each peer, `wg show` printed an `endpoint`, the `allowed ips`, and
`latest handshake: 1 second ago`. **The handshake line is the one to look at.** No handshake
line means the two machines never agreed on keys: a wrong public key, a wrong endpoint, or a
firewall in between.

### Step 4. From `desk` to `lab`: the hub must forward

```sh
# on desk
ping -c 2 -W 2 10.44.0.3
```

```
2 packets transmitted, 0 received, 100% packet loss, time 1014ms
```

Both can reach `hub`, and they cannot reach each other. The packet from `desk` arrives at `hub`
addressed to `lab`, and a Linux machine drops packets that are not for itself unless told to
pass them on:

```sh
# on hub
sudo sysctl -w net.ipv4.ip_forward=1
```

Then the same `ping` from `desk`: `2 packets transmitted, 2 received`.

To keep it after a restart:
`echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/90-forward.conf`.

### Step 5. A service on the private network only

```sh
# on lab
cd ~/notes && python3 -m http.server 8080 --bind 10.44.0.3
```

```sh
# on desk
curl -s -m 5 http://10.44.0.3:8080/note.txt; echo "curl exit $?"
curl -s -m 5 http://198.51.100.3:8080/note.txt; echo "curl exit $?"
```

```
the harvest is on thursday
curl exit 0
curl exit 7
```

Through the private network: the note. Through the ordinary network: no connection.

And the wire, watched on `hub` during these two commands:

| Where `hub` looked | What it looked for | Found |
|---|---|---|
| the wire (`ens4`) | lines with the sentence | 0 |
| the wire (`ens4`) | UDP packets on port 51820 | 30 |
| its own tunnel interface (`wg0`) | lines with the sentence | **2** |

Read the last row twice. **The hub reads everything it relays.** `desk` encrypts for `hub`,
`hub` decrypts, looks at the address, and encrypts again for `lab`. A private network with a
machine in the middle is private from the wire, and not from that machine. If the hub is a
rented server, the company that rents it out is in that position too.

### Step 6. Without the hub in the middle

If `desk` and `lab` can reach each other directly, they can be peers of each other. Add to
`desk`'s `wg0.conf`, with `ListenPort = 51820` under `[Interface]`:

```ini
[Peer]
# lab, directly
PublicKey = <the public key of lab>
Endpoint = 198.51.100.3:51820
AllowedIPs = 10.44.0.3/32
```

and to `lab`'s, with `ListenPort = 51820` under `[Interface]` too:

```ini
[Peer]
# desk, directly
PublicKey = <the public key of desk>
Endpoint = 198.51.100.1:51820
AllowedIPs = 10.44.0.2/32
```

**Both name the other's address.** My first version gave only `desk` an `Endpoint`. Then `lab`
knows where `desk` is only after `desk` has spoken. After a restart of `lab`'s tunnel it had
forgotten (`sudo wg show wg0 endpoints` printed `(none)` for `desk`), a connection from `lab`
to `desk` failed with "No route to host", and in one run it took 70 seconds until `desk` spoke
again. A nightly job on `lab` found this, not a test of mine.

Restart on both: `sudo wg-quick down wg0 && sudo wg-quick up wg0`. A `/32` is more exact than
`/24`, so packets for `10.44.0.3` now take the direct peer, and everything else still goes to
`hub`. The same check as before:

| Where `hub` looked | What it looked for | Found |
|---|---|---|
| its own tunnel interface (`wg0`) | lines with the sentence | 0 |
| the wire (`ens4`) | packets from `desk` to port 51820 of `lab` | 6 |

The cost: each such pair needs to know the other's address, and one of them must be reachable.
Two machines that are each behind a home router usually are not reachable for each other. Then
the hub in the middle is what remains, and you choose a hub you trust.

### Step 7. A machine the others do not know

A check that must fail. `desk` gets a new private key that `hub` has never seen (the good one is
kept, and put back afterwards):

```sh
# on desk
sudo wg-quick down wg0
sudo sh -c 'umask 077; cp /etc/wireguard/private.key /etc/wireguard/private.key.good; wg genkey > /etc/wireguard/private.key'
sudo wg-quick up wg0
ping -c 2 -W 2 10.44.0.1
sudo wg show wg0 latest-handshakes
```

```
2 packets transmitted, 0 received, 100% packet loss, time 1005ms
<the public key of hub>	0
```

A handshake time of `0` means "never". `hub` did not answer at all: WireGuard stays silent
towards anyone whose key it does not know. From outside, the port looks closed.

Put the good key back: `sudo wg-quick down wg0`, then
`sudo mv /etc/wireguard/private.key.good /etc/wireguard/private.key`, then `sudo wg-quick up wg0`.

### Step 8. The second lock: a firewall on `lab`

Suppose the server on `lab` is started carelessly, bound to every address:

```sh
# on lab
cd ~/notes && python3 -m http.server 8080 --bind 0.0.0.0
```

From `desk`, `curl -s -m 5 http://198.51.100.3:8080/note.txt` printed the note again. The
private network did not help: the service was simply offered on both networks.

A firewall on `lab` that accepts port 8080 from the tunnel only, in the file
`/etc/nftables.conf`:

```
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    chain input {
        type filter hook input priority 0; policy drop;
        ct state established,related accept
        iif "lo" accept
        tcp dport 22 accept
        udp dport 51820 accept
        iifname "wg0" tcp dport 8080 accept
        icmp type echo-request accept
    }
}
```

Line by line: drop what no rule accepts; accept answers to connections this machine opened;
accept the machine talking to itself; accept SSH; accept WireGuard's own port; accept port 8080
**only when it arrives through `wg0`**; answer `ping`.

```sh
# on lab
sudo nft -f /etc/nftables.conf
sudo systemctl enable nftables
```

```sh
# on desk
curl -s -m 5 http://198.51.100.3:8080/note.txt; echo "curl exit $?"
curl -s -m 5 http://10.44.0.3:8080/note.txt; echo "curl exit $?"
```

```
curl exit 28
the harvest is on thursday
curl exit 0
```

Exit 28 is a timeout: the packet was dropped. **Before you load a rule set with `policy drop`
on a machine you reach only over the network, be sure the SSH rule is in it.** Without it you
lock yourself out.

### Step 9. At every start

```sh
# on each machine
sudo wg-quick down wg0
sudo systemctl enable --now wg-quick@wg0
```

After a restart of all three machines: `wg-quick@wg0` was `active` on each, the firewall on
`lab` had its rules, `net.ipv4.ip_forward` was 1 on `hub`, and `ping` from `desk` reached
`10.44.0.3` and `10.44.0.1`. The `python3` server was gone: it was a program in a terminal, not
a service.

## 5. OpenVPN: the same network, built the older way

OpenVPN is twenty years older than WireGuard. It runs as an ordinary program, not in the
kernel, and it speaks TLS, the protocol of `https`. You meet it wherever an institution or a
company runs a VPN, so it is worth having built one once.

The form shown here uses **certificate fingerprints** (OpenVPN 2.6 and later). Each machine makes
its own certificate, and the others are told its fingerprint. That is the same idea as
WireGuard's public keys. The classic form uses a certificate authority, which signs each
machine's certificate. It suits large installations and is not shown here.

Here `hub` is the server, `10.55.0.1`. `desk` gets `10.55.0.2` and `lab` gets `10.55.0.3`.

### Step 1. A certificate on each machine

```sh
# on hub
sudo openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 \
    -keyout /etc/openvpn/server/hub.key -out /etc/openvpn/server/hub.crt \
    -nodes -sha256 -days 3650 -subj '/CN=hub'
sudo chmod 600 /etc/openvpn/server/hub.key
sudo openssl x509 -fingerprint -sha256 -noout -in /etc/openvpn/server/hub.crt
```

```
sha256 Fingerprint=DC:53:C7:AC:…
```

On `desk` and `lab` the same, with `/etc/openvpn/client/desk.key`, `desk.crt` and `/CN=desk`
(and `lab`). The `.key` file is the private key and stays where it was made. The fingerprint is
public. `-nodes` stores the key without a passphrase, which a service that starts by itself
needs. `/CN=desk` is the name the server will know this machine by.

### Step 2. The server

`/etc/openvpn/server/learn.conf` on `hub`:

```
dev tun
proto udp
port 1194
topology subnet
server 10.55.0.0 255.255.255.0
cert hub.crt
key hub.key
dh none
<peer-fingerprint>
<the fingerprint of desk>
<the fingerprint of lab>
</peer-fingerprint>
client-config-dir ccd
keepalive 10 60
persist-key
persist-tun
verb 3
```

A fixed address for each client, by its name:

```sh
# on hub
sudo mkdir -p /etc/openvpn/server/ccd
echo "ifconfig-push 10.55.0.2 255.255.255.0" | sudo tee /etc/openvpn/server/ccd/desk
echo "ifconfig-push 10.55.0.3 255.255.255.0" | sudo tee /etc/openvpn/server/ccd/lab
sudo systemctl enable --now openvpn-server@learn
```

### Step 3. The clients

`/etc/openvpn/client/learn.conf` on `desk` (on `lab` with `lab.crt` and `lab.key`):

```
client
dev tun
proto udp
remote 198.51.100.2 1194
nobind
cert desk.crt
key desk.key
peer-fingerprint <the fingerprint of hub>
persist-key
persist-tun
verb 3
```

```sh
# on desk and on lab
sudo systemctl enable --now openvpn-client@learn
sudo journalctl -u openvpn-client@learn | grep "Initialization Sequence Completed"
```

That last line in the journal is OpenVPN's "the tunnel is up". Then, on `desk`,
`ping -c 2 10.55.0.1` and `ping -c 2 10.55.0.3` both answered. The server's journal said which
encryption it had agreed on: `Control Channel: TLSv1.3` and `Data Channel: cipher 'AES-256-GCM'`.

### Step 4. The firewall did not know the new interface

```sh
# on desk
curl -s -m 5 http://10.55.0.3:8080/note.txt; echo "curl exit $?"
```

```
curl exit 28
```

The firewall of section 4 accepts port 8080 from `wg0`. OpenVPN's interface is `tun0`. One more
line in `/etc/nftables.conf` on `lab`, then `sudo nft -f /etc/nftables.conf`:

```
        iifname "tun0" tcp dport 8080 accept
```

After that the same `curl` printed the note. **A firewall rule that names an interface protects
you from a new interface until you decide otherwise.** That is the behaviour you want, and it
feels like a fault the first time.

### Step 5. The wire, and a stranger

| Where `hub` looked | What it looked for | Found |
|---|---|---|
| the wire (`ens4`) | lines with the sentence | 0 |
| the wire (`ens4`) | UDP packets on port 1194 | 36 |
| its own tunnel interface (`tun0`) | lines with the sentence | 2 |

As with WireGuard's hub: the server reads what it relays. OpenVPN has no direct mode between
two clients. Everything passes the server.

A client with a certificate the server does not list (made as in step 1, and never told to
`hub`) did not get in. Its log has no "Initialization Sequence Completed", and the server's
journal says:

```
TLS Error: TLS handshake failed
```

## 6. A model on `lab`, and jichi on `desk`

Now the case this page was written for. A model server runs on `lab`. It listens on
`127.0.0.1:1234`, as LM Studio and llama.cpp do by default. jichi runs on `desk`.

*How the lab did it:* the model really ran in LM Studio on the computer that hosts the three
virtual machines, and was handed to `lab`'s port with `ssh -R 127.0.0.1:1234:127.0.0.1:1234`
(section 3). From `lab`'s point of view that is a model server bound to `127.0.0.1`, which is
all this section needs.

**Step 1. From outside, nothing:**

```sh
# on desk
curl -s -m 5 http://198.51.100.3:1234/v1/models > /dev/null; echo "curl exit $?"
curl -s -m 5 http://10.44.0.3:1234/v1/models > /dev/null; echo "curl exit $?"
```

```
curl exit 28
curl exit 28
```

Not from the ordinary network, and not from the private one either. The model server is bound to
`127.0.0.1`, and the firewall would drop the packet in any case.

**Step 2. An SSH tunnel inside the private network:**

Give the far machine a name for its role, once, in `~/.ssh/config` on `desk`:

```
Host lab-private
    HostName 10.44.0.3
    User you
```

```sh
# on desk
ssh -f -N -L 1234:127.0.0.1:1234 lab-private
curl -s -m 10 http://127.0.0.1:1234/v1/models | grep -c bonsai
```

```
1
```

Two layers, on purpose. WireGuard decides **which machines** can talk to `lab` at all. SSH
decides **which user** on those machines gets the model. The model server never listens on
anything but `127.0.0.1`. This is the form to prefer.

The other form is to bind the model server to the private address (`10.44.0.3`) and add a
firewall rule, as in section 4, step 8. Then every user and every program on every machine of
the private network can use the model. That is right for a shared model server and wrong for
one that is yours alone.

**Step 3. jichi's configuration on `desk`,** in the file `~/.jichi`:

```json
{
  "models": [
    { "name": "lab", "provider": "openai", "model": "prism-ml/bonsai-27b",
      "apiBase": "http://127.0.0.1:1234/v1", "contextLength": 16384,
      "roles": ["chat", "edit", "apply", "summarize"] }
  ]
}
```

**Step 4. Ask jichi whether it works:**

```sh
# on desk, in a project directory
jichi doctor --live < /dev/null
```

Among its lines:

```
✓ model server reachable
    lab: http://127.0.0.1:1234/v1
✓ the server lists this model
    prism-ml/bonsai-27b is in the server's /v1/models listing
✓ --live: tool calling observed "native" (configured "native")
```

**Step 5. Two turns.** One that only talks, and one where the model must use a tool and use
what the tool returns:

```sh
# on desk
echo "The lorry for the harvest leaves at 06:40 from gate 7." > plan.txt
jichi -p "Answer in one short sentence: what does a VPN encrypt?" < /dev/null
jichi -p "Read the file plan.txt with your file tool and answer with the departure time and the gate number only." < /dev/null
```

The first answered in 2 to 4 seconds (two runs): "A VPN encrypts all data traffic traveling between your device
and the VPN server, protecting it from interception by eavesdroppers or network administrators."
(Between your device **and the VPN server**: the model states the hub's position correctly.)
The second printed `[tool read_file -> ok]` and `06:40, gate 7`, in 2 to 3 seconds.

**Step 6. What a closed tunnel looks like.** With the SSH tunnel of step 2 closed:

```sh
jichi -p "Say hello." < /dev/null; echo "jichi exit $?"
```

```
error: http error
jichi exit 1
```

Know this line. When a run fails at once with it, look at the tunnel before you look at
anything else.

## 7. What the model can reach on your private network

The machine jichi runs on is now inside a network of your other machines. So is the model's
shell. Measured on `desk`, with the note server on `lab` (`10.44.0.3:8080`) and the same model:

| The model was asked to | Mode | Result |
|---|---|---|
| fetch the address with its URL tool | default | refused: "a private, loopback or link-local address" |
| fetch the address with its URL tool | `--auto` | refused, the same words |
| run `curl` on the address in its shell | default, headless | the shell call was an error; no note |
| run `curl` on the address in its shell | `--auto` | **the note** |

jichi's URL tool will not fetch a private address, whatever the mode. Its shell tool is a shell:
in `--auto`, a command the model writes reaches whatever the machine reaches.

So the question "which machines do I put into the private network?" is also the question "what
may a model's shell command reach?". [`AGENT_SECURITY.md`](AGENT_SECURITY.md) takes it from
here.

## 8. Which of the three, when

| | SSH tunnel | WireGuard | OpenVPN |
|---|---|---|---|
| Administrator rights | none | on every machine | on every machine |
| Connects | one port to one port | whole machines | whole machines |
| Two machines directly, no middle | yes | yes, if one is reachable | no, always the server |
| Configuration, hub of this page | one command | 12 lines | 17 lines and a directory |
| Runs in | a user's program | the kernel | a system program |
| Silent to strangers | no, the port answers | yes | no, it answers with TLS |
| Passes where only TCP 443 is open | no | no, it is UDP only | yes, with `proto tcp` and `port 443` |
| Restarts by itself | no | yes, as a service | yes, as a service |

- **Take an SSH tunnel** for one service between two machines, or where you have no
  administrator rights.
- **Take WireGuard** for your own machines. It is small enough to understand entirely.
- **Take OpenVPN** where a network lets only web traffic out, or where the other side already
  runs it.
- **They combine.** Section 6 used SSH inside WireGuard. An institution's VPN, which you do not
  run, can carry your own WireGuard or SSH inside it.

A product such as Tailscale or ZeroTier builds a WireGuard-like network for you and solves the
"neither machine is reachable" problem with servers of its own. It was not tried here. If you
use one, the company that runs it decides which machines are in your network. That is a matter
of trust, not of technique.

## 9. Mistakes made while running this

All of these are mine, from the morning this page was run.

1. **A kill that killed itself, twice.** To restart the note server I ran, as one remote command,
   `pkill -f http.server; … python3 -m http.server …`. `pkill -f` matches against whole command
   lines, and the shell that ran this line had the pattern in its own. It killed itself, the
   server never started, and the next check said "curl exit 56". I then wrote the pattern as
   `[h]ttp.server`, a well-known trick, and it still matched: the start command later in the
   same line contains the plain text. *What stops it:* the kill is a command of its own.
2. **`systemctl restart` on an interface brought up by hand.** I had run `wg-quick up wg0` and
   then `systemctl enable wg-quick@wg0`. Enabled is not started. The later `restart` tried to
   create `wg0`, found it there, and failed with ``wg-quick: `wg0' already exists``. The old
   configuration kept running, and my next measurement was of the old configuration. *What
   stops it:* `wg-quick down wg0`, then `systemctl enable --now` (step 9), and `wg show` after
   every change.
3. **A directory where a file belongs.** I made `~/.jichi/config.json`. jichi's user
   configuration is the file `~/.jichi`. jichi said so in plain words: "config path is a
   directory, not a file".
4. **A peer that could not call first.** Told in section 4, step 6: one side of the direct
   connection had no `Endpoint` for the other. Every check I ran went from `desk` to `lab`, so
   every check passed. The first connection in the other direction, hours later, failed.
   *What stops it:* test each connection from both ends.
5. **The exit code of the wrong program.** My first record of section 6 said "exit 0" for the
   run with the closed tunnel. I had written `jichi … | tail -n 3; echo "exit $?"`, and `$?`
   was `tail`'s. jichi's own code was 1. The commands on this page do not pipe a program whose
   exit code they then print.

And one thing that was a plan and not a mistake, but will be yours: in section 5, step 4, the
firewall refused the new tunnel. I expected it. The first time it happens to you, you will
search for the fault in OpenVPN.

## 10. What was not tested, and what may differ on your machines

- **One morning, one kernel, one distribution.** Debian 12 in virtual machines. Package names,
  paths (`/etc/openvpn/server`) and service names differ elsewhere.
- **No real Internet in between.** No home router, no address translation, no changing address,
  no lossy line. `PersistentKeepalive` is in the configuration for exactly those cases and was
  not exercised by this lab.
- **IPv4 only.** Nothing here was tried with IPv6.
- **No names.** Every address was typed as a number. Name resolution inside a private network
  is a subject of its own.
- **No telephone, no Windows, no macOS.** Both VPNs have clients for them. None was run.
- **OpenVPN over TCP port 443 was not run.** The row in section 8 is from its manual.
- **No speed measurement.** Nothing here says which of the three is faster.
- **No key rotation, no revocation drill.** Removing a lost machine is described (delete its
  public key or fingerprint, restart) and was not rehearsed beyond the "stranger" checks.
- **The packet capture proves an absence only as far as it looked.** "0 lines with the sentence"
  means the plain text was not on the wire. It does not prove the encryption is strong. For that
  you rely on the people who analysed WireGuard and TLS.
- **The model was a real local one, the model server's place was simulated** (section 6): it
  ran on the hosting computer and was forwarded into `lab`.

## 11. Terms

The words jichi's own documents lean on are defined in one place,
[`VOCABULARY.md`](VOCABULARY.md). The words of this page:

- **Bind:** the choice of address a serving program listens on.
- **Endpoint:** the address and port on the ordinary network where a VPN peer is found.
- **Fingerprint:** a short value computed from a certificate, used to recognise it.
- **Forwarding:** a machine passing on packets that are addressed to another machine.
- **Handshake:** the exchange in which two machines prove their keys and agree on the
  encryption of a session.
- **Hub and spoke:** a network in which every machine talks to one central machine, and to the
  others through it.
- **Interface:** a machine's attachment to a network, real (`ens4`) or made by software (`wg0`).
- **Peer:** in WireGuard, another machine whose public key you have listed.
- **Tunnel:** an encrypted connection that carries other connections.
- **The wire:** every machine and cable between two machines that carries their packets.

## Appendix: the three machines on one computer

No administrator rights on the hosting computer are needed, only QEMU and a Debian 12 "generic
cloud" image. For each machine: a disk that stores only the differences to the image, a small
disk with a user and your SSH key, and two network cards. The first card is the machine's way
out (for `apt-get`) and your way in (a local port for SSH). The second is the shared segment.

```sh
# for machine number i (1, 2, 3) with name $name; $base is the Debian image
qemu-img create -f qcow2 -b "$base" -F qcow2 "$name.qcow2" 8G
xorriso -as mkisofs -volid cidata -joliet -rock -output "$name-seed.iso" user-data meta-data
qemu-system-x86_64 -enable-kvm -cpu host -m 1536 -smp 2 -display none -daemonize \
  -drive "file=$name.qcow2,if=virtio" -drive "file=$name-seed.iso,if=virtio,media=cdrom" \
  -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$((2300 + i))-:22" \
  -device "virtio-net-pci,netdev=n0,mac=52:54:00:aa:00:0$i" \
  -netdev "socket,id=n1,mcast=230.0.0.44:23044,localaddr=127.0.0.1" \
  -device "virtio-net-pci,netdev=n1,mac=52:54:00:bb:00:0$i"
```

`user-data` is a cloud-init file that names a user, gives it `sudo`, and lists your public SSH
key. `meta-data` holds two lines, `instance-id:` and `local-hostname:`. In each machine, give
the second card its address: `sudo ip addr add 198.51.100.$i/24 dev ens4` and
`sudo ip link set ens4 up`. To keep it over a restart, a file
`/etc/systemd/network/20-segment.network` with a `[Match]` on the card's `MACAddress` and a
`[Network]` section with the `Address`.

`localaddr=127.0.0.1` keeps the shared segment on the hosting computer. Without it, QEMU sends
the segment's packets to your real network.

## Read further

- [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md): which machines to connect, for development
  and for testing.
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): what changes when an agent is inside the network.
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md): which data belongs on which machine.
- [`REMOTE_SSH.md`](REMOTE_SSH.md): driving jichi on another machine over SSH.
- [`CONTAINER_TUTORIAL.md`](CONTAINER_TUTORIAL.md): a container around jichi's shell, with one
  network door.
- [`LOCAL_MODELS.md`](LOCAL_MODELS.md): model servers on your own machines.
- The WireGuard paper: Jason A. Donenfeld, "WireGuard: Next Generation Kernel Network Tunnel",
  NDSS 2017. The manual pages `wg(8)`, `wg-quick(8)`, `openvpn(8)`, `ssh(1)` and `nft(8)`.

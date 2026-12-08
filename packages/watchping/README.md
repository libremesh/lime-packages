# Watchping

Checks reachability of given host(s) through particular interface(s) (e.g. 8.8.8.8 on WAN).    
Action hooks are run from /etc/watchping/*.d/    
Configuration is done in /etc/config/system.

## Configuration
The configuration passed to the service /etc/init.d/watchping is read from /etc/config/system.

The default configuration is meant to check the internet connection:
```
config watchping 'watchping'
	option interface 'wan'
	option timeout '2m'
	option pinghosts '4.2.2.2 141.1.1.1 8.8.8.8'
	option pinginterval '20s'

config watchping 'watchping6'
	option interface 'wan6'
	option timeout '2m'
	option pinghosts '2001:470:20::2 2620:fe::fe 2606:4700:4700::1111'
	option pinginterval '20s'
```

The possible options for a watchping task are:
- `interface`: the value is used for hookname if hookname is unspecified, the value is passed to hooks
    - unset or blank `''` is used to ping internet targets from a device without a wan interface
- `timeout`: watchping timeout
- `pinghosts`: list of hosts to ping
- `pinginterval`: watchping interval
- `hookname`: hooks directory i.e. /etc/watchping/internet-ok.d or /etc/watchping/internet-fail.d
- `device`: specific network device to use i.e. lan1_17
- `forcedelay`: default `'15s'` a minimum delay to wait for normal network devices to appear at boot.
- `pinghosts_mode`: default `''`:
    - `''`: run /etc/watchping/hookname-ok.d/ hooks if a single host is up.
            Stop after the first target reachable to allow to use a list with multiple hosts that are likely online but sending fewer pings
    - `'all'`: run /etc/watchping/hookname-ok.d/ hooks when all targets are reachable and run fail hooks if a single host fails
- `enabled`: set `'0'` to disable a system.watchping's section without removing it

Ping to internet from a device without a wan interface via i.e. a babeld route
```
config watchping 'watchping'
    option interface ''
    option timeout '2m'
    option pinghosts '1.1.1.1 9.9.9.9'
    option pinginterval '20s'
    option hookname 'internet'
#   option device 'lan'
#   option forcedelay '20s'
#   option pinghosts_mode 'all'
```

### Hooks
Action hooks are run from /etc/watchping/hookname-ok.d/ and /etc/watchping/hookname-fail.d/ 

The following env variables are passed from /usr/bin/watchping to action hooks:
- `INTERFACE='$interface'`: a user of this is `babeld-auto-gw-mode` which calls via ubus `network.interface.$interface status`
- `DEVICE='$device'`
- `PINGHOSTS_MODE='$pinghosts_mode'`
- `HOSTS='$hosts'`: all pinghosts if ok, only fail_hosts if fail

### How it works

Standalone usage:
```
`/usr/bin/watchping '' '20' '192.168.0.5 192.168.0.6 192.168.0.7' '10' 'internet'`
```

1. the service `/etc/init.d/watchping` loads configs and starts a watchping_task for each system.watchping section
2. the command `/usr/bin/watchping_task`:
    - handle the delays, this allow tasks to run in parallel
    - handle the validation part, this helps to:
        - to avoid duplicating the similar checks in the service and in the daemon
        - to keep the daemon /usr/bin/watchping as little as possible ~3KB
    - if an interface is passed it tries to get its ifname from /var/state/network and pass it to `/usr/bin/watchping` as a device to use for pings
    - if an `ifname` is not found it fallback to use the `$interface` as a device
    - if the network device do not exist the command do not start, the whole service is restarted when the interface come up from a procd service triggers
3. the command `/usr/bin/watchping` do the actual watchping job: running hooks when ok/fail conditions are met and passing hooks the env variables

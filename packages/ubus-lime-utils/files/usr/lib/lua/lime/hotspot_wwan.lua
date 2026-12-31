#!/usr/bin/env lua
--! SPDX-License-Identifier: AGPL-3.0-only
--!
--! Copyright (C) 2021 LibreMesh.org
--! Copyright 2021 Santiago Piccinini <spiccinini@altermindi.net>

local utils = require("lime.utils")
local config = require("lime.config")
local iwinfo = require("iwinfo")
local wireless = require("lime.wireless")

local pkg = {}

--! checkout ap_match_encryption for supported encryptions
pkg.DEFAULT_ENCRYPTION = "psk2"
pkg.DEFAULT_SSID = "internet"
pkg.DEFAULT_PASSWORD = "internet"
pkg.DEFAULT_RADIO = "radio0"
pkg.GENERIC_SECTION_NAME = "hotspot_wwan"
pkg.IFACE_SECTION_NAME = "lm_client_wwan"
pkg.IFACE_NAME = "client-wwan"
pkg.FIREWALL_ZONE_SECTION = "lm_client_wwan_zone"
pkg.FIREWALL_FORWARDING_SECTION = "lm_client_wwan_fwd"
pkg.FIREWALL_RULE_SECTION = "lm_client_wwan_private"
pkg.PRIVATE_NETWORKS = "10.0.0.0/8 172.16.0.0/12 192.168.0.0/16"
--! Lower priority than the cabled WAN, whose default route has metric 0
pkg.ROUTE_METRIC = 20
--! Seconds to wait for an address before going back to the previous config
pkg.CONNECT_TIMEOUT = 90
pkg.ERROR_FILE = "/tmp/hotspot_wwan_error"

--! WPA versions accepted by each encryption, as in the iwinfo wpa bitmask
local ENCRYPTION_WPA_VERSIONS = {
	["psk"] = { 1 },
	["psk2"] = { 2 },
	["psk-mixed"] = { 1, 2 },
	["sae"] = { 4 },
	["sae-mixed"] = { 2, 4 },
}

--! "wifi reload" does not remove the open mesh interfaces that were disabled, and
--! they would keep the radio on their channel, so they are removed here.
function pkg._apply_command(ifaces_to_remove)
	local cmd = "lime-config"
	for _, ifname in pairs(ifaces_to_remove or {}) do
		cmd = cmd .. "; iw dev " .. utils.shell_quote(ifname) .. " del"
	end
	return cmd .. "; wifi reload; /etc/init.d/firewall reload"
end

function pkg._apply_change()
	--! watchping has to stop checking the interface that is removed
	local restart_watchping = "[ -e /etc/init.d/watchping ] && /etc/init.d/watchping restart"
	utils.execute_daemonized("{ " .. pkg._apply_command() .. "; " .. restart_watchping .. "; }")
end

--! While the client is not connected the access points of the same radio can be
--! down, so a wrong password could lock the user out. Undo it if it fails.
function pkg._apply_and_watch(ifaces_to_remove)
	utils.execute_daemonized(
		"{ "
			.. pkg._apply_command(ifaces_to_remove)
			.. "; lua -e 'require(\"lime.hotspot_wwan\").watch_connection()'; }"
	)
end

function pkg._has_address()
	return utils.unsafe_shell("ip -4 addr show dev " .. pkg.IFACE_NAME .. " 2>/dev/null"):match("inet ") ~= nil
end

function pkg._sleep(seconds)
	os.execute("sleep " .. tonumber(seconds))
end

--! The stored config of the client. Other processes can change it, so do not use
--! the values cached by the uci cursor.
local function read_client_config()
	local uci = config.get_uci_cursor()
	uci:unload(config.UCI_NODE_NAME)
	return table.concat(uci:get(config.UCI_NODE_NAME, pkg.GENERIC_SECTION_NAME, "uci_set") or {}, "\n")
end

function pkg.watch_connection()
	local watched_config = read_client_config()
	for _ = 1, pkg.CONNECT_TIMEOUT / 5 do
		pkg._sleep(5)
		--! it was disabled, or replaced by another one that has its own watcher
		if watched_config == "" or read_client_config() ~= watched_config then
			return true
		end
		if pkg._has_address() then
			return true
		end
	end
	utils.log("hotspot_wwan: no connection after %d seconds, disabling it", pkg.CONNECT_TIMEOUT)
	pkg.disable()
	utils.write_file(pkg.ERROR_FILE, "connection failed")
	return false
end

function pkg._has_internet()
	for _, host in pairs({ "8.8.8.8", "1.1.1.1" }) do
		if os.execute("ping -c 1 -W 2 -I " .. pkg.IFACE_NAME .. " " .. host .. " >/dev/null 2>&1") == 0 then
			return true
		end
	end
	return false
end

--! Details of the network in use. "internet" is about this network only, the node
--! can have other ways to reach the internet.
function pkg.client()
	local uci = config.get_uci_cursor()
	local radio = uci:get("wireless", pkg.IFACE_SECTION_NAME, "device")
	if not radio then
		return {}
	end
	return {
		ssid = uci:get("wireless", pkg.IFACE_SECTION_NAME, "ssid"),
		radio = radio,
		band = uci:get("wireless", radio, "band"),
		internet = pkg._has_internet(),
	}
end

local function is_mesh_iface(iface)
	return wireless.is_mesh(iface) or iface.apup == "1"
end

--! Count the mesh neighbours seen on each interface by batman-adv and babeld
function pkg._links_by_iface()
	local links = {}
	local function count(output, pattern)
		local seen = {}
		for line in output:gmatch("[^\n]+") do
			local ifname = line:match(pattern)
			if ifname then
				--! drop the VLAN of the protocol: lan2_29 -> lan2
				ifname = ifname:gsub("_%d+$", "")
				seen[ifname] = (seen[ifname] or 0) + 1
			end
		end
		--! the same neighbour is usually seen by both protocols
		for ifname, amount in pairs(seen) do
			links[ifname] = math.max(links[ifname] or 0, amount)
		end
	end
	count(utils.unsafe_shell("batctl n 2>/dev/null"), "^%s*(%S+)%s+%x%x:%x%x:%x%x:%x%x:%x%x:%x%x%s")
	count(utils.unsafe_shell("printf 'dump\\nquit\\n' | nc ::1 30003 2>/dev/null"), "^add neighbour .* if (%S+) reach")
	return links
end

--! List the radios with their mesh usage, to choose which one can be a client
function pkg.radios()
	local uci = config.get_uci_cursor()
	local links = pkg._links_by_iface()
	local radios = {}
	local wired_links = 0

	uci:foreach("wireless", "wifi-device", function(dev)
		local radio = { name = dev[".name"], band = dev.band, mesh = false, mesh_links = 0 }
		for _, iface in pairs(wireless.get_radio_ifaces(radio.name)) do
			if is_mesh_iface(iface) then
				radio.mesh = true
				for ifname, amount in pairs(links) do
					local peer_prefix = iface.apup_peer_ifname_prefix
					if ifname == iface.ifname or (peer_prefix and utils.stringStarts(ifname, peer_prefix)) then
						radio.mesh_links = radio.mesh_links + amount
					end
				end
			end
		end
		table.insert(radios, radio)
	end)

	for ifname, amount in pairs(links) do
		if not ifname:match("^wlan") then
			wired_links = wired_links + amount
		end
	end

	table.sort(radios, function(a, b)
		return a.name < b.name
	end)
	return { radios = radios, wired_links = wired_links }
end

local function has_wpa_version(ap, version)
	return math.floor((ap.encryption.wpa or 0) / version) % 2 == 1
end

--! Return the uci encryption for a scanned AP, nil when it is not supported
function pkg._ap_encryption(ap)
	local enc = ap.encryption
	if not enc or not enc.enabled then
		return "none"
	end
	if enc.wep then
		return nil
	end
	for _, suite in pairs(enc.auth_suites or {}) do
		if suite ~= "PSK" and suite ~= "SAE" then
			return nil
		end
	end
	if has_wpa_version(ap, 4) then
		return has_wpa_version(ap, 2) and "sae-mixed" or "sae"
	end
	if has_wpa_version(ap, 2) then
		return has_wpa_version(ap, 1) and "psk-mixed" or "psk2"
	end
	return has_wpa_version(ap, 1) and "psk" or nil
end

local function scan_radio(radio)
	for _, iface in pairs(wireless.get_radio_ifaces(radio)) do
		local iface_type = iface.ifname and iwinfo.type(iface.ifname)
		if iface_type then
			return iwinfo[iface_type].scanlist(iface.ifname) or {}
		end
	end
	return {}
end

--! List the networks around, strongest first. A network with many APs is listed
--! once per radio. Own mesh and hidden networks are left out.
function pkg.scan()
	local uci = config.get_uci_cursor()
	local networks = {}
	uci:foreach("wireless", "wifi-device", function(dev)
		local by_ssid = {}
		for _, ap in pairs(scan_radio(dev[".name"])) do
			if ap.ssid and ap.ssid ~= "" and ap.mode == "Master" then
				local known = by_ssid[ap.ssid]
				if not known or ap.signal > known.signal then
					by_ssid[ap.ssid] = {
						ssid = ap.ssid,
						radio = dev[".name"],
						band = dev.band,
						channel = ap.channel,
						signal = ap.signal,
						encryption = pkg._ap_encryption(ap) or "unsupported",
					}
				end
			end
		end
		for _, network in pairs(by_ssid) do
			table.insert(networks, network)
		end
	end)
	table.sort(networks, function(a, b)
		if a.signal == b.signal then
			return a.ssid < b.ssid
		end
		return a.signal > b.signal
	end)
	return networks
end

--! Return the reason why the arguments can not be used, nil if they are fine
function pkg._validate(ssid, password, encryption, radio)
	if type(ssid) ~= "string" or #ssid < 1 or #ssid > 32 or ssid:match("%c") then
		return "invalid ssid"
	end
	if encryption ~= "none" then
		if not ENCRYPTION_WPA_VERSIONS[encryption] then
			return "unsupported encryption"
		end
		local is_hex_key = type(password) == "string" and #password == 64 and password:match("^%x+$")
		if
			type(password) ~= "string"
			or password:match("%c")
			or #password < 8
			or (#password > 63 and not is_hex_key)
		then
			return "invalid password"
		end
	end
	if config.get_uci_cursor():get("wireless", radio) ~= "wifi-device" then
		return "radio not found"
	end
end

--! Create a client connection to a wifi hotspot. When disable_mesh is true the
--! mesh of this radio is turned off until disable() is called. The mesh of the
--! other radios and of the cabled ports is not changed.
function pkg.enable(ssidArg, passwordArg, encryptionArg, radioArg, disable_mesh)
	local uci = config.get_uci_cursor()
	local encryption = encryptionArg or pkg.DEFAULT_ENCRYPTION
	local ssid = ssidArg or pkg.DEFAULT_SSID
	local password = passwordArg or pkg.DEFAULT_PASSWORD
	local radio = radioArg or pkg.DEFAULT_RADIO

	local uci_set = {
		"wireless." .. radio .. ".disabled=0",
		"wireless." .. radio .. ".channel=auto",
		"wireless." .. pkg.IFACE_SECTION_NAME .. "=wifi-iface",
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".device=" .. radio,
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".network=" .. pkg.IFACE_SECTION_NAME,
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".mode=sta",
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".ifname=" .. pkg.IFACE_NAME,
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".ssid=" .. ssid,
		"wireless." .. pkg.IFACE_SECTION_NAME .. ".encryption=" .. encryption,
		"network." .. pkg.IFACE_SECTION_NAME .. "=interface",
		"network." .. pkg.IFACE_SECTION_NAME .. ".proto=dhcp",
		"network." .. pkg.IFACE_SECTION_NAME .. ".metric=" .. pkg.ROUTE_METRIC,
		--! treat the other network as a WAN: not trusted, and with NAT
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. "=zone",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".name=wwan",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".network=" .. pkg.IFACE_SECTION_NAME,
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".input=REJECT",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".output=ACCEPT",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".forward=DROP",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".masq=1",
		"firewall." .. pkg.FIREWALL_ZONE_SECTION .. ".mtu_fix=1",
		"firewall." .. pkg.FIREWALL_FORWARDING_SECTION .. "=forwarding",
		"firewall." .. pkg.FIREWALL_FORWARDING_SECTION .. ".src=lan",
		"firewall." .. pkg.FIREWALL_FORWARDING_SECTION .. ".dest=wwan",
		--! share the internet, but not the devices of the other network
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. "=rule",
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".name=Block private networks of wwan",
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".src=lan",
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".dest=wwan",
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".proto=all",
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".dest_ip=" .. pkg.PRIVATE_NETWORKS,
		"firewall." .. pkg.FIREWALL_RULE_SECTION .. ".target=REJECT",
	}
	if encryption ~= "none" then
		table.insert(uci_set, "wireless." .. pkg.IFACE_SECTION_NAME .. ".key=" .. password)
	end
	local ifaces_to_remove = {}
	if disable_mesh then
		for _, iface in pairs(wireless.get_radio_ifaces(radio)) do
			if wireless.is_mesh(iface) then
				table.insert(uci_set, "wireless." .. iface[".name"] .. ".disabled=1")
				table.insert(ifaces_to_remove, iface.ifname)
			elseif iface.apup == "1" then
				--! this one is also the access point for the users, keep it
				table.insert(uci_set, "wireless." .. iface[".name"] .. ".apup=0")
			end
		end
	end

	uci:set(config.UCI_NODE_NAME, pkg.GENERIC_SECTION_NAME, "generic_uci_config")
	uci:set(config.UCI_NODE_NAME, pkg.GENERIC_SECTION_NAME, "uci_set", uci_set)
	uci:commit(config.UCI_NODE_NAME)
	os.remove(pkg.ERROR_FILE)
	pkg._apply_and_watch(ifaces_to_remove)
	return true
end

local function ap_match_encryption(ap, encryption)
	local ap_encryption = pkg._ap_encryption(ap)
	if ap_encryption == nil or ap_encryption == "none" or encryption == "none" then
		return ap_encryption == encryption
	end
	for _, version in pairs(ENCRYPTION_WPA_VERSIONS[encryption] or {}) do
		if has_wpa_version(ap, version) then
			return true
		end
	end
	return false
end

function pkg._is_safe(ssid, encryption, radio, disable_mesh, hidden)
	local ifaces = wireless.get_radio_ifaces(radio)
	if utils.tableLength(ifaces) == 0 then
		return true
	end
	for _, iface in pairs(ifaces) do
		if is_mesh_iface(iface) and not disable_mesh then
			return false, "radio has mesh ifaces"
		end
	end
	--! hidden networks do not show their name in the scan
	if hidden then
		return true
	end
	for _, ap in pairs(scan_radio(radio)) do
		if ap.ssid == ssid and ap_match_encryption(ap, encryption) then
			return true
		end
	end
	return false, "hotspot ap not found"
end

function pkg.safe_enable(ssidArg, passwordArg, encryptionArg, radioArg, disable_mesh, hidden)
	--! Enables the hotpost client only if the hotpost is already available
	--! in order to avoid clients from ap interfaces to be kicked out.
	local encryption = encryptionArg or pkg.DEFAULT_ENCRYPTION
	local ssid = ssidArg or pkg.DEFAULT_SSID
	local password = passwordArg or pkg.DEFAULT_PASSWORD
	local radio = radioArg or pkg.DEFAULT_RADIO

	local invalid = pkg._validate(ssid, password, encryption, radio)
	if invalid then
		return false, invalid
	end

	local is_safe, reason = pkg._is_safe(ssid, encryption, radio, disable_mesh, hidden)
	if is_safe then
		return pkg.enable(ssid, password, encryption, radio, disable_mesh)
	else
		return false, reason
	end
end

function pkg.disable()
	local uci = config.get_uci_cursor()

	uci:delete(config.UCI_NODE_NAME, pkg.GENERIC_SECTION_NAME)
	uci:commit(config.UCI_NODE_NAME)
	uci:delete("system", "hotspot_watchping")
	uci:commit("system")
	--! lime-config does not clean up these ones
	uci:delete("network", pkg.IFACE_SECTION_NAME)
	uci:commit("network")
	uci:delete("firewall", pkg.FIREWALL_ZONE_SECTION)
	uci:delete("firewall", pkg.FIREWALL_FORWARDING_SECTION)
	uci:delete("firewall", pkg.FIREWALL_RULE_SECTION)
	uci:commit("firewall")
	os.remove(pkg.ERROR_FILE)
	pkg._apply_change()
	return true
end

function pkg.status()
	local uci = config.get_uci_cursor()
	local connected = false
	local signal

	local enabled = false

	if uci:get(config.UCI_NODE_NAME, pkg.GENERIC_SECTION_NAME) then
		enabled = true
	end

	for _, station in pairs(iwinfo.nl80211.assoclist(pkg.IFACE_NAME)) do
		connected = true
		signal = station["signal"]
	end

	local error_message
	if not enabled and utils.file_exists(pkg.ERROR_FILE) then
		error_message = utils.read_file(pkg.ERROR_FILE)
	end

	return { connected = connected, signal = signal, enabled = enabled, error = error_message }
end

return pkg

local test_utils = require("tests.utils")
local config = require("lime.config")
local hotspot_wwan = require("lime.hotspot_wwan")
local iwinfo = require("iwinfo")
local utils = require("lime.utils")

local uci

stub(hotspot_wwan, "_apply_change", function()
	return ""
end)
stub(hotspot_wwan, "_apply_and_watch", function()
	return ""
end)

local function config_uci_hotspot_radio()
	uci:set("wireless", "radio0", "wifi-device")
	uci:set("wireless", "radio0", "type", "mac80211")
	uci:set("wireless", "radio0", "channel", "4")
	uci:set("wireless", "radio0", "band", "5g")
	uci:set("wireless", "radio0", "macaddr", "01:23:45:67:89:AB")
	uci:set("wireless", "radio0", "disabled", "0")

	uci:set("wireless", "lm_client_wwan", "wifi-iface")
	uci:set("wireless", "lm_client_wwan", "device", "radio0")
	uci:set("wireless", "lm_client_wwan", "network", "lm_client_wwan")
	uci:set("wireless", "lm_client_wwan", "mode", "sta")
	uci:set("wireless", "lm_client_wwan", "ifname", "client-wan")
	uci:commit("wireless")
end

describe("hotspot_wwan tests #hotspot_wwan", function()
	local snapshot -- to revert luassert stubs and spies

	it("test enable default args", function()
		local status = hotspot_wwan.status("radio1")
		assert.is_false(status.enabled)

		hotspot_wwan.enable()
		uci:load("wireless")
		local expected = {
			"wireless.radio0.disabled=0",
			"wireless.radio0.channel=auto",
			"wireless.lm_client_wwan=wifi-iface",
			"wireless.lm_client_wwan.device=radio0",
			"wireless.lm_client_wwan.network=lm_client_wwan",
			"wireless.lm_client_wwan.mode=sta",
			"wireless.lm_client_wwan.ifname=client-wwan",
			"wireless.lm_client_wwan.ssid=internet",
			"wireless.lm_client_wwan.encryption=psk2",
			"network.lm_client_wwan=interface",
			"network.lm_client_wwan.proto=dhcp",
			"network.lm_client_wwan.metric=20",
			"firewall.lm_client_wwan_zone=zone",
			"firewall.lm_client_wwan_zone.name=wwan",
			"firewall.lm_client_wwan_zone.network=lm_client_wwan",
			"firewall.lm_client_wwan_zone.input=REJECT",
			"firewall.lm_client_wwan_zone.output=ACCEPT",
			"firewall.lm_client_wwan_zone.forward=DROP",
			"firewall.lm_client_wwan_zone.masq=1",
			"firewall.lm_client_wwan_zone.mtu_fix=1",
			"firewall.lm_client_wwan_fwd=forwarding",
			"firewall.lm_client_wwan_fwd.src=lan",
			"firewall.lm_client_wwan_fwd.dest=wwan",
			"firewall.lm_client_wwan_private=rule",
			"firewall.lm_client_wwan_private.name=Block private networks of wwan",
			"firewall.lm_client_wwan_private.src=lan",
			"firewall.lm_client_wwan_private.dest=wwan",
			"firewall.lm_client_wwan_private.proto=all",
			"firewall.lm_client_wwan_private.dest_ip=10.0.0.0/8 172.16.0.0/12 192.168.0.0/16",
			"firewall.lm_client_wwan_private.target=REJECT",
			"wireless.lm_client_wwan.key=internet",
		}
		assert.is.equal("generic_uci_config", uci:get(config.UCI_NODE_NAME, "hotspot_wwan"))
		assert.are.same(expected, uci:get(config.UCI_NODE_NAME, "hotspot_wwan", "uci_set"))

		hotspot_wwan.disable()
		assert.is_nil(uci:get(config.UCI_NODE_NAME, "hotspot_wwan"))
	end)

	it("test hotspot_wwan_enable with args", function()
		local status
		local retval = hotspot_wwan.enable(nil, "mypass", nil, "radio1")
		assert.is_true(retval)
		assert.is.equal("generic_uci_config", uci:get(config.UCI_NODE_NAME, "hotspot_wwan"))

		status = hotspot_wwan.status("radio1")
		assert.is_true(status.enabled)

		retval = hotspot_wwan.disable("radio1")
		assert.is_true(retval)
		assert.is_nil(uci:get(config.UCI_NODE_NAME, "hotspot_wwan"))

		status = hotspot_wwan.status("radio1")
		assert.is_false(status.enabled)
	end)

	it("test hotspot_wwan_get_status when not connected", function()
		local status = hotspot_wwan.status("radio1")
		assert.is_false(status.connected)
	end)

	it("test hotspot_wwan_is_connected when connected", function()
		local sta = iwinfo.fake.gen_assoc_station("HT20", "HT40", -66, 50, 10000, 300, 120)
		local assoclist = { ["AA:BB:CC:DD:EE:FF"] = sta }
		iwinfo.fake.set_assoclist(hotspot_wwan.IFACE_NAME, assoclist)

		local status = hotspot_wwan.status("radio1")
		assert.is_true(status.connected)
		assert.is.equal(-66, status.signal)
	end)

	it("test is_safe is true when no mesh ifaces configured", function()
		uci:set("wireless", "radio0", "wifi-device")
		uci:set("wireless", "radio0", "type", "mac80211")
		uci:set("wireless", "radio0", "channel", "4")
		uci:set("wireless", "radio0", "band", "5g")
		uci:set("wireless", "radio0", "macaddr", "01:23:45:67:89:AB")
		uci:set("wireless", "radio0", "disabled", "0")
		uci:commit("wireless")

		local is_safe = hotspot_wwan._is_safe("internet", "psk2", "radio0")
		assert.is_true(is_safe)
	end)

	it("test is_safe is false when mesh ifaces configured", function()
		uci:set("wireless", "radio0", "wifi-device")
		uci:set("wireless", "radio0", "type", "mac80211")
		uci:set("wireless", "radio0", "channel", "4")
		uci:set("wireless", "radio0", "band", "5g")
		uci:set("wireless", "radio0", "macaddr", "01:23:45:67:89:AB")
		uci:set("wireless", "radio0", "disabled", "0")

		uci:set("wireless", "lm_wlan0_mesh_radio", "wifi-iface")
		uci:set("wireless", "lm_wlan0_mesh_radio", "device", "radio0")
		uci:set("wireless", "lm_wlan0_mesh_radio", "network", "lm_net_wlan0_mesh")
		uci:set("wireless", "lm_wlan0_mesh_radio", "mode", "mesh")
		uci:set("wireless", "lm_wlan0_mesh_radio", "ifname", "wlan0-mesh")
		uci:set("wireless", "lm_wlan0_mesh_radio", "mesh_id", "LiMe")
		uci:commit("wireless")
		local is_safe = hotspot_wwan._is_safe("internet", "psk2", "radio0")
		assert.is_false(is_safe)
	end)

	it("test is_safe", function()
		config_uci_hotspot_radio()
		local ap = {
			["encryption"] = { ["enabled"] = true, ["wpa"] = 2 },
			["ssid"] = "internet",
			["mode"] = "Master",
		}
		iwinfo.fake.set_scanlist("client-wan", { ap })
		local is_safe = hotspot_wwan._is_safe("internet", "psk2", "radio0")
		assert.is_true(is_safe)
	end)

	it("test is_safe is false when encryption does not match", function()
		config_uci_hotspot_radio()
		local ap = {
			["encryption"] = { ["enabled"] = false, ["wpa"] = 0 },
			["ssid"] = "internet",
			["mode"] = "Master",
		}
		iwinfo.fake.set_scanlist("client-wan", { ap })
		local is_safe = hotspot_wwan._is_safe("internet", "psk2", "radio0")
		assert.is_false(is_safe)
	end)

	it("test hotspot_wwan_is_safe when no ifaces configured", function()
		local is_safe = hotspot_wwan._is_safe("internet", "internet", "psk2")
		assert.is_true(is_safe)
	end)

	--! Two radios in the mesh, as in the default configuration
	local function config_two_mesh_radios()
		for index, band in pairs({ [0] = "2g", [1] = "5g" }) do
			local radio = "radio" .. index
			uci:set("wireless", radio, "wifi-device")
			uci:set("wireless", radio, "band", band)
			for _, mode in pairs({ "ap", "mesh" }) do
				local section = "lm_wlan" .. index .. "_" .. mode .. "_" .. radio
				uci:set("wireless", section, "wifi-iface")
				uci:set("wireless", section, "device", radio)
				uci:set("wireless", section, "mode", mode)
				uci:set("wireless", section, "ifname", "wlan" .. index .. "-" .. mode)
			end
		end
		uci:commit("wireless")
	end

	local function gen_ap(ssid, signal, wpa, extra)
		local ap = iwinfo.fake.scanlist_gen_station(ssid, 6, signal, "aa:bb:cc:dd:ee:ff", "Master", 50)
		ap.encryption.enabled = wpa ~= 0
		ap.encryption.wpa = wpa
		ap.encryption.auth_suites = wpa ~= 0 and { "PSK" } or {}
		for key, value in pairs(extra or {}) do
			ap.encryption[key] = value
		end
		return ap
	end

	local function get_uci_set()
		return uci:get(config.UCI_NODE_NAME, "hotspot_wwan", "uci_set")
	end

	it("test enable turns off only the mesh of the chosen radio", function()
		config_two_mesh_radios()
		hotspot_wwan.enable("foo", "password", "psk2", "radio1", true)
		assert.stub(hotspot_wwan._apply_and_watch).was.called_with({ "wlan1-mesh" })
		assert.is_not_nil(hotspot_wwan._apply_command({ "wlan1-mesh" }):match("iw dev '?wlan1%-mesh'? del"))
		local uci_set = get_uci_set()
		assert.is_true(utils.has_value(uci_set, "wireless.lm_wlan1_mesh_radio1.disabled=1"))
		assert.is_false(utils.has_value(uci_set, "wireless.lm_wlan1_ap_radio1.disabled=1"))
		for _, option in pairs(uci_set) do
			assert.is_nil(option:match("wlan0"))
			assert.is_nil(option:match("network%.lm_net_"))
		end
	end)

	it("test enable keeps the mesh when it was not asked to disable it", function()
		config_two_mesh_radios()
		hotspot_wwan.enable("foo", "password", "psk2", "radio1")
		for _, option in pairs(get_uci_set()) do
			assert.is_nil(option:match("_mesh_"))
		end
	end)

	it("test enable turns off APuP but keeps its access point", function()
		config_two_mesh_radios()
		uci:set("wireless", "lm_wlan0_ap_radio0", "apup", "1")
		hotspot_wwan.enable("foo", "password", "psk2", "radio0", true)
		local uci_set = get_uci_set()
		assert.is_true(utils.has_value(uci_set, "wireless.lm_wlan0_ap_radio0.apup=0"))
		assert.is_false(utils.has_value(uci_set, "wireless.lm_wlan0_ap_radio0.disabled=1"))
	end)

	it("test enable an open network does not set a key", function()
		hotspot_wwan.enable("foo", nil, "none", "radio0")
		for _, option in pairs(get_uci_set()) do
			assert.is_nil(option:match("%.key="))
		end
	end)

	it("test is_safe with mesh ifaces needs disable_mesh", function()
		config_two_mesh_radios()
		iwinfo.fake.set_scanlist("wlan1-ap", { gen_ap("foo", -50, 2) })
		local is_safe, reason = hotspot_wwan._is_safe("foo", "psk2", "radio1")
		assert.is_false(is_safe)
		assert.is.equal("radio has mesh ifaces", reason)
		assert.is_true(hotspot_wwan._is_safe("foo", "psk2", "radio1", true))
		--! the network has to be seen by the chosen radio
		is_safe, reason = hotspot_wwan._is_safe("foo", "psk2", "radio0", true)
		assert.is_false(is_safe)
		assert.is.equal("hotspot ap not found", reason)
		assert.is_true(hotspot_wwan._is_safe("foo", "psk2", "radio0", true, true))
	end)

	it("test is_safe accepts mixed encryptions", function()
		config_uci_hotspot_radio()
		for wpa, encryptions in pairs({
			[0] = { none = true, psk2 = false },
			[3] = { psk2 = true, ["psk-mixed"] = true, sae = false, none = false },
			[4] = { sae = true, psk2 = false },
			[6] = { psk2 = true, ["sae-mixed"] = true, none = false },
		}) do
			iwinfo.fake.set_scanlist("client-wan", { gen_ap("foo", -50, wpa) })
			for encryption, expected in pairs(encryptions) do
				assert.is.equal(expected, (hotspot_wwan._is_safe("foo", encryption, "radio0")))
			end
		end
	end)

	it("test scan", function()
		config_two_mesh_radios()
		iwinfo.fake.set_scanlist("wlan0-ap", {
			gen_ap("weak", -90, 2),
			gen_ap("both", -70, 6),
			gen_ap("both", -60, 6),
			gen_ap("", -40, 2),
			gen_ap(nil, -40, 2),
			gen_ap("corp", -80, 2, { auth_suites = { "802.1X" } }),
			gen_ap("old", -85, 0, { enabled = true, wep = true }),
		})
		iwinfo.fake.set_scanlist("wlan1-ap", { gen_ap("both", -65, 2), gen_ap("open", -75, 0) })
		local result = {}
		for _, network in pairs(hotspot_wwan.scan()) do
			table.insert(
				result,
				table.concat({ network.ssid, network.radio, network.band, network.signal, network.encryption }, " ")
			)
		end
		assert.are.same({
			"both radio0 2g -60 sae-mixed",
			"both radio1 5g -65 psk2",
			"open radio1 5g -75 none",
			"corp radio0 2g -80 unsupported",
			"old radio0 2g -85 unsupported",
			"weak radio0 2g -90 psk2",
		}, result)
	end)

	it("test radios counts radio and cable links", function()
		config_two_mesh_radios()
		stub(utils, "unsafe_shell", function(cmd)
			if cmd:match("batctl") then
				return [[
[B.A.T.M.A.N. adv 2025.4-openwrt-8, MainIF/MAC: wlan0-mesh_29/02:58:47:b0:42:bc (bat0/1e:27:02:2e:b2:b9 BATMAN_IV)]
IF             Neighbor              last-seen
    wlan0-mesh_29	  02:95:39:aa:bb:01    0.120s
    wlan0-mesh_29	  02:95:39:aa:bb:02    0.320s
      lan2_29	  02:95:39:aa:bb:03    0.220s
]]
			end
			return [[
BABEL 1.0
add interface lan2_17 up true ipv6 fe80::1 ipv4 10.13.66.188
add neighbour 5581 address fe80::2 if lan2_17 reach ffff ureach 0000 rxcost 256 txcost 256 cost 256
add neighbour 5582 address fe80::3 if wlan0-mesh_17 reach ffff ureach 0000 rxcost 256 txcost 256 cost 256
add neighbour 5583 address fe80::4 if wan_17 reach ffff ureach 0000 rxcost 256 txcost 256 cost 256
ok
]]
		end)
		assert.are.same({
			radios = {
				{ name = "radio0", band = "2g", mesh = true, mesh_links = 2 },
				{ name = "radio1", band = "5g", mesh = true, mesh_links = 0 },
			},
			wired_links = 2,
		}, hotspot_wwan.radios())
	end)

	it("test safe_enable validates the arguments", function()
		uci:set("wireless", "radio0", "wifi-device")
		local function reason(...)
			return select(2, hotspot_wwan.safe_enable(...))
		end
		assert.is.equal("invalid ssid", reason("", "password", "psk2", "radio0"))
		assert.is.equal("invalid ssid", reason("a\nb", "password", "psk2", "radio0"))
		assert.is.equal("invalid ssid", reason(string.rep("a", 33), "password", "psk2", "radio0"))
		assert.is.equal("invalid password", reason("foo", "short", "psk2", "radio0"))
		assert.is.equal("invalid password", reason("foo", string.rep("z", 64), "psk2", "radio0"))
		assert.is.equal("unsupported encryption", reason("foo", "password", "wep", "radio0"))
		assert.is.equal("radio not found", reason("foo", "password", "psk2", "radio7"))
		assert.is_nil(reason("foo", string.rep("a", 64), "psk2", "radio0"))
	end)

	it("test disable cleans the firewall and the network", function()
		uci:set("firewall", "lm_client_wwan_zone", "zone")
		uci:set("firewall", "lm_client_wwan_fwd", "forwarding")
		uci:set("firewall", "lm_client_wwan_private", "rule")
		uci:set("network", "lm_client_wwan", "interface")
		uci:commit("firewall")
		uci:commit("network")
		hotspot_wwan.enable()
		hotspot_wwan.disable()
		assert.is_nil(uci:get("firewall", "lm_client_wwan_zone"))
		assert.is_nil(uci:get("firewall", "lm_client_wwan_fwd"))
		assert.is_nil(uci:get("firewall", "lm_client_wwan_private"))
		assert.is_nil(uci:get("network", "lm_client_wwan"))
	end)

	it("test watch_connection goes back when there is no connection", function()
		stub(hotspot_wwan, "_sleep", function() end)
		local has_address = true
		stub(hotspot_wwan, "_has_address", function()
			return has_address
		end)
		hotspot_wwan.enable("foo", "password", "psk2", "radio0")
		assert.is_true(hotspot_wwan.watch_connection())
		assert.is_true(hotspot_wwan.status().enabled)

		has_address = false
		assert.is_false(hotspot_wwan.watch_connection())
		local status = hotspot_wwan.status()
		assert.is_false(status.enabled)
		assert.is.equal("connection failed", status.error)

		hotspot_wwan.enable("foo", "password", "psk2", "radio0")
		assert.is_nil(hotspot_wwan.status().error)
		hotspot_wwan.disable()
	end)

	it("test client", function()
		stub(hotspot_wwan, "_has_internet", function()
			return false
		end)
		assert.are.same({}, hotspot_wwan.client())
		config_uci_hotspot_radio()
		uci:set("wireless", "lm_client_wwan", "ssid", "Ana's phone")
		assert.are.same(
			{ ssid = "Ana's phone", radio = "radio0", band = "5g", internet = false },
			hotspot_wwan.client()
		)
	end)

	it("test watch_connection does not undo a newer connection", function()
		stub(hotspot_wwan, "_has_address", function()
			return false
		end)
		stub(hotspot_wwan, "_sleep", function()
			--! done by another process, so with another cursor
			local other = require("uci").cursor(uci:get_confdir())
			other:set(config.UCI_NODE_NAME, "hotspot_wwan", "uci_set", { "wireless.radio0.disabled=0" })
			other:commit(config.UCI_NODE_NAME)
		end)
		hotspot_wwan.enable("foo", "password", "psk2", "radio0")
		assert.is_true(hotspot_wwan.watch_connection())
		assert.stub(hotspot_wwan._sleep).was.called(1)
		assert.is_true(hotspot_wwan.status().enabled)
		hotspot_wwan.disable()
	end)

	before_each("", function()
		snapshot = assert:snapshot()
		uci = test_utils.setup_test_uci()
	end)

	after_each("", function()
		snapshot:revert()
		test_utils.teardown_test_uci(uci)
	end)
end)

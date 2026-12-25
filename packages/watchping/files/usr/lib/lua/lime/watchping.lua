local config = require("lime.config")

local watchping = {}

watchping.DEFAULT_IPV4_HOSTS = "9.9.9.9 1.1.1.1"
watchping.DEFAULT_IPV6_HOSTS = "2620:fe::fe 2606:4700:4700::1111"
watchping.GENERATED_OPTION = "lime_generated_pinghosts"

local function ensure_section(uci, section, interface)
	if uci:get_all("system", section) == nil then
		uci:set("system", section, "watchping")
		uci:set("system", section, "interface", interface)
		uci:set("system", section, "timeout", "2m")
		uci:set("system", section, "pinginterval", "20s")
	end
end

local function is_generated_or_legacy_default(section, current_hosts, generated_hosts)
	if current_hosts == nil or current_hosts == generated_hosts then
		return true
	end

	--! Versions before configurable targets generated these values without
	--! recording that they were generated. Treat only the exact former
	--! single-host defaults as generated; every other value is user-managed.
	if generated_hosts == nil then
		return (section == "watchping" and current_hosts == "8.8.8.8")
			or (section == "watchping6" and current_hosts == "2001:470:20::2")
	end

	return false
end

local function configure_section(uci, section, interface, option, default_hosts)
	ensure_section(uci, section, interface)

	local desired_hosts = config.get("network", option, default_hosts)
	local current_hosts = uci:get("system", section, "pinghosts")
	local generated_hosts = uci:get("system", section, watchping.GENERATED_OPTION)

	if is_generated_or_legacy_default(section, current_hosts, generated_hosts) then
		uci:set("system", section, "pinghosts", desired_hosts)
		uci:set("system", section, watchping.GENERATED_OPTION, desired_hosts)
	end
end

function watchping.configure()
	local uci = config.get_uci_cursor()

	configure_section(uci, "watchping", "wan", "watchping_ipv4_hosts", watchping.DEFAULT_IPV4_HOSTS)
	configure_section(uci, "watchping6", "wan6", "watchping_ipv6_hosts", watchping.DEFAULT_IPV6_HOSTS)
	uci:commit("system")
end

return watchping

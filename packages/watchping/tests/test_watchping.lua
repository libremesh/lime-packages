local config = require("lime.config")
local test_utils = require("tests.utils")
local watchping = require("lime.watchping")

local uci = nil

local function set_lime_network_option(option, value)
	uci:set(config.UCI_CONFIG_NAME, "network", "lime")
	uci:set(config.UCI_CONFIG_NAME, "network", option, value)
end

describe("watchping lime configuration #watchping", function()
	it("uses privacy-respecting default ping targets", function()
		watchping.configure()

		assert.are.equal("9.9.9.9 1.1.1.1", uci:get("system", "watchping", "pinghosts"))
		assert.are.equal(
			"2620:fe::fe 2606:4700:4700::1111",
			uci:get("system", "watchping6", "pinghosts")
		)
	end)

	it("writes ping targets configured in lime network options", function()
		set_lime_network_option("watchping_ipv4_hosts", "192.0.2.1 192.0.2.2")
		set_lime_network_option("watchping_ipv6_hosts", "2001:db8::1 2001:db8::2")

		watchping.configure()

		assert.are.equal("192.0.2.1 192.0.2.2", uci:get("system", "watchping", "pinghosts"))
		assert.are.equal("2001:db8::1 2001:db8::2", uci:get("system", "watchping6", "pinghosts"))
	end)

	it("reads targets through the lime config file layering", function()
		test_utils.write_uci_file(
			uci,
			config.UCI_COMMUNITY_NAME,
			[[
config lime network
	option watchping_ipv4_hosts '192.0.2.1'
	option watchping_ipv6_hosts '2001:db8::1'
]]
		)
		test_utils.write_uci_file(
			uci,
			config.UCI_NODE_NAME,
			[[
config lime network
	option watchping_ipv4_hosts '192.0.2.2'
]]
		)

		config.uci_autogen()
		watchping.configure()

		assert.are.equal("192.0.2.2", uci:get("system", "watchping", "pinghosts"))
		assert.are.equal("2001:db8::1", uci:get("system", "watchping6", "pinghosts"))
	end)

	it("does not overwrite user-managed system pinghosts", function()
		uci:set("system", "watchping", "watchping")
		uci:set("system", "watchping", "pinghosts", "192.0.2.10")
		uci:set("system", "watchping6", "watchping")
		uci:set("system", "watchping6", "pinghosts", "2001:db8::10")

		watchping.configure()

		assert.are.equal("192.0.2.10", uci:get("system", "watchping", "pinghosts"))
		assert.are.equal("2001:db8::10", uci:get("system", "watchping6", "pinghosts"))
	end)

	it("does not overwrite user-managed system pinghosts even when lime options exist", function()
		set_lime_network_option("watchping_ipv4_hosts", "192.0.2.1")
		uci:set("system", "watchping", "watchping")
		uci:set("system", "watchping", "pinghosts", "192.0.2.10")

		watchping.configure()

		assert.are.equal("192.0.2.10", uci:get("system", "watchping", "pinghosts"))
	end)

	it("migrates exact legacy generated defaults", function()
		uci:set("system", "watchping", "watchping")
		uci:set("system", "watchping", "pinghosts", "8.8.8.8")
		uci:set("system", "watchping6", "watchping")
		uci:set("system", "watchping6", "pinghosts", "2001:470:20::2")

		watchping.configure()

		assert.are.equal("9.9.9.9 1.1.1.1", uci:get("system", "watchping", "pinghosts"))
		assert.are.equal(
			"2620:fe::fe 2606:4700:4700::1111",
			uci:get("system", "watchping6", "pinghosts")
		)
	end)

	it("updates lime-managed pinghosts when lime configuration changes", function()
		set_lime_network_option("watchping_ipv4_hosts", "192.0.2.1")
		watchping.configure()
		assert.are.equal("192.0.2.1", uci:get("system", "watchping", "pinghosts"))

		uci:set(config.UCI_CONFIG_NAME, "network", "watchping_ipv4_hosts", "192.0.2.2")
		watchping.configure()

		assert.are.equal("192.0.2.2", uci:get("system", "watchping", "pinghosts"))
	end)

	before_each(function()
		uci = test_utils.setup_test_uci()
	end)

	after_each(function()
		test_utils.teardown_test_uci(uci)
	end)
end)

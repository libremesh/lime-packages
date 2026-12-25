#!/usr/bin/lua

if os.getenv("ACTION") ~= "post" then
	return
end

require("lime.watchping").configure()

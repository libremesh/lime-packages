include $(TOPDIR)/rules.mk

PKG_NAME?=$(notdir ${CURDIR})

# from https://github.com/openwrt/luci/blob/master/luci.mk
# default package version follow this scheme:
# [year].[day_of_year].[seconds_of_day]~[commit_short_hash] eg. 24.322.80622~a403707
PKG_VERSION?=$(if $(DUMP),x,$(strip $(shell \
    if git log -1 >/dev/null 2>/dev/null; then \
      set -- $$(git log -1 --format="%ct %h" --abbrev=7); \
        secs="$$(($$1 % 86400))"; \
        yday="$$(date --utc --date="@$$1" "+%y.%j")"; \
        printf '%s.%05d~%s' "$$yday" "$$secs" "$$2"; \
    else \
      echo "0"; \
    fi; \
)))

PKG_BUILD_DIR?=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Build/Compile
	@rm -rf ./build || true
	@mkdir ./build
	[ ! -d ./files ] || $(CP) ./files ./build
	$$(call Build/remove_comments_sh)
	$$(call Build/remove_comments_lua)
endef

ifndef Package/$(PKG_NAME)/install
define Package/$(PKG_NAME)/install
	$(INSTALL_DIR) $(1)/
	[ ! -d ./build/files ] || $(CP) ./build/files/* $(1)/
endef
endif

define Build/Configure
endef

# Remove comments sh
# files_sh_list:
# Extract the first line and include files with the shebang '#!/bin/sh'
# Include all uci-defaults which are sourced and could not contain a shebang
# Remove then the duplicated uci-defaults
#
# sed -e '/^.[ \t]*#\([^!].*\|\)$$/d'
# Handle comments that start after a series of spaces and/or tabs
# Remove lines that continue with a '#' preserving '#!'
# These are removed: '	 # I do not pass', '	 #remove-me', '	#'
# These pass: '#! I'm evaluated later', '# I'm evaluated later', '	 #! I do pass', '	 #!keep-me', '	#!'
#
# sed -e '/^$$/d'
# # Remove blank lines
#
# grep -Pv '(?=^((?!SPDX|Copyright|Copyleft|^#!).)*$$)^#'
# Handle comments that start at the beginning of the line
# Remove lines starting with '#', preserving '#!', '# SPDX-etc', '# Copyright-etc':
# '#!' means preserve shebangs, and functional comments to keep (to avoid when possible)
# These pass: '#!/bin/sh', '# SPDX', '# Copyright', '#! nice coloured prompt', '	#! comments-after-a-tab', '	#!'

define Build/remove_comments_sh
#!/bin/bash
files_sh_list=$$(printf "$$(grep -rm1 '^' files | grep ':#!/bin/sh' | cut -d':' -f1) $$(ls files/etc/uci-defaults/*)" | sort -u); \
for f in $$files_sh_list; do sed $$f \
	-e '/^.[ \t]*#\([^!].*\|\)$$/d' \
	-e '/^$$/d' | \
	grep -Pv '(?=^((?!SPDX|Copyright|Copyleft|^#!).)*$$)^#' \
	> ./build/$$f; \
done
endef

# Remove comments lua
# files_lua_list:
# Extract the first line and include files with the shebangs '#!/usr/bin/lua' or '#!/usr/bin/env lua'
#
# Do the same done for sh with lua, replacing '#' with '--' so shebangs are untouched
# These are removed: '-- I get removed', '	--me-too', '	--',
# These pass: '--! I pass', '	--! I pass too', '	--!', '-- SPDX', '-- Copyright'
define Build/remove_comments_lua
#!/bin/bash
files_lua_list=$$(grep -rm1 '^' files | grep ':#!/\(usr/bin/lua\|usr/bin/env lua\)' | cut -d':' -f1); \
for f in $$files_lua_list; do sed $$f \
	-e '/^.[ \t]*--\([^!].*\|\)$$/d' \
	-e '/^$$/d' | \
	grep -Pv '(?=^((?!SPDX|Copyright|Copyleft|^--!).)*$$)^--' \
	> ./build/$$f; \
done
endef

# Further notes on remove_comments:
# A sh script that dynamically adds a script do:
# - preserve shebangs
# - if the script is sh: sh comments are removed
# - if the script is lua: lua comments are not removed
# A lua script that dynamically adds a script do:
# - shebangs are untouched
# - if the script is sh: sh comments are not removed
# - if the script is lua: lua comments are removed
# A sh or lua script that dynamically add plain-text (i.e. via cat<<EOF) gets blanklines removed
# use a dummy tab to preserve the blankline like packages/lime-system/files/etc/uci-defaults/90-customize-profile

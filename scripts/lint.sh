#!/bin/bash

if [ "$(which uv shellcheck luacheck | grep -c -v "not found")" = "3" ]; then
	cat <<EOF

Update the dependencies needed to run linting:
- shfmt-py and stylua:
	uv self update
	uv add shfmt-py && uv tool install git+https://github.com/johnnymorganz/stylua
- shellcheck and lua-check:
	apt update -y; apt upgrade -y

EOF

else
	cat <<EOF
Install missing dependencies with:

curl -LsSf https://astral.sh/uv/install.sh | sh

apt-get -y install lua-check shellcheck

EOF
	exit 1
fi

echo "Check sh scripts with shellcheck"
LOG_LEVEL=0 ./tools/ci/lint/sh.sh

echo "Check lua scripts with luacheck"
./tools/ci/lint/lua.sh | grep -v OK

echo "Format sh scripts with shfmt-py, and lua code with stylua"
./tools/ci/lint/format.sh

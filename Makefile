SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

all: ipa

ipa:
	bash sandbox-app/build.sh 2>&1 | tee /tmp/app_build.log

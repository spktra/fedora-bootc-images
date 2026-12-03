# Build the bootc images locally or in CI.
#   make                       # build all images for FEDORA_VERSION
#   make k3s-server FEDORA_VERSION=44
#   make push                  # push all images (both tags)
FEDORA_VERSION ?= 45
K3S_VERSION    ?= v1.37.2+k3s1
REGISTRY       ?= ghcr.io/spktra
DATE           ?= $(shell date +%Y%m%d)
PODMAN         ?= podman

PREFIX := $(REGISTRY)/fedora-bootc
IMAGES := base podman k3s-server k3s-agent
BASE   := $(PREFIX)-base:$(FEDORA_VERSION)

BUILD = $(PODMAN) build --build-arg FEDORA_VERSION=$(FEDORA_VERSION)
tags  = -t $(PREFIX)-$(1):$(FEDORA_VERSION) -t $(PREFIX)-$(1):$(FEDORA_VERSION)-$(DATE)

.PHONY: all $(IMAGES) push
all: $(IMAGES)

base:
	$(BUILD) --pull=newer $(call tags,base) base

podman: base
	$(BUILD) --build-arg BASE_IMAGE=$(BASE) $(call tags,$@) podman

k3s-server k3s-agent: base
	$(BUILD) --build-arg BASE_IMAGE=$(BASE) --build-arg K3S_VERSION=$(K3S_VERSION) \
		--target $@ $(call tags,$@) k3s

push:
	for image in $(IMAGES); do \
		for tag in $(FEDORA_VERSION) $(FEDORA_VERSION)-$(DATE); do \
			$(PODMAN) push $(PREFIX)-$$image:$$tag || exit 1; \
		done; \
	done

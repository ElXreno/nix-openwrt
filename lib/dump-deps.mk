include .config

curdir := package
-include tmp/.packagedeps

base_dirs    := $(sort $(package-) $(package-y) $(package-m))
host_dirs    := $(foreach d,$(base_dirs),$(if $(buildtypes-$(d)),$(d)/$(buildtypes-$(d))))
all_dirs     := $(sort $(base_dirs) $(host_dirs))
selected_dirs := $(sort $(package-y) $(package-m))

$(foreach d,$(all_dirs),\
  $(if $($(curdir)/$(d)/compile),\
    $(info DEPS:$(d):$(patsubst $(curdir)/%/compile,%,$($(curdir)/$(d)/compile)))))

$(foreach d,$(selected_dirs),$(info SELECTED:$(d)))

.PHONY: __dump
__dump: ;@true

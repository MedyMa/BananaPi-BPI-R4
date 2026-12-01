
# File modes from submodule checkouts and xz's thread mode affect the archive hash.
Validate/git-submodules-xz = $(Validate/git)
define DownloadMethod/git-submodules-xz
	( umask 022; unset TAR_OPTIONS XZ_DEFAULTS; export XZ_OPT=-T1; \
		$(call DownloadMethod/git,$(1),$(2)) ) && \
		printf '%s  %s\n' '$(MIRROR_HASH)' '$(DL_DIR)/$(FILE)' | sha256sum -c -
endef

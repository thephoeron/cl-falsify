#!/bin/bash
# MKCL: the prebuilt package from nixpkgs-unstable, fetched from Nix's
# binary cache (cache.nixos.org).  MKCL's developers publish source only,
# with no binaries, so this is a third-party binary build, allowed for MKCL
# as an exception, as Clasp's nightly is.  Nix is installed first, from its
# pinned, checksummed release installer, which checks the hash of the Nix
# tarball it downloads.
#
# max-jobs 0 stops Nix from building anything here: if the cache has no
# MKCL binary for the current nixpkgs-unstable, this step fails rather
# than building MKCL from source.
source "$(dirname "$0")/lib.sh"
NIX_VERSION=2.36.1
fetch "https://releases.nixos.org/nix/nix-$NIX_VERSION/install" install-nix
check_sha install-nix 70747cfedea7aa9306e0aed7344736d95602c7c85578a2d4b5f23e9a3f1bcd36
sh install-nix --no-daemon --yes --no-modify-profile
set +u
source "$HOME/.nix-profile/etc/profile.d/nix.sh"
set -u
nix-channel --list
# nix-build, not nix-env: nix-env would also build a profile locally,
# which max-jobs 0 forbids.
NIXPKGS="$HOME/.nix-defexpr/channels/nixpkgs"
MKCL_OUT=$(nix-build "$NIXPKGS" --option max-jobs 0 --no-out-link -A mkcl)
MKCL="$MKCL_OUT/bin/mkcl"
echo "mkcl: $MKCL"
# nixpkgs wraps MKCL so that it compiles through GCC 16, whose default C
# standard (C23) rejects the C that MKCL 1.1.11 generates: a function
# pointer declared with () takes no arguments in C23.  Every compile-file
# then fails, Quicklisp's own install included.  Compiling as gnu17, the
# default of GCC 14 and earlier, fixes that; it changes no Lisp code.
make_runner "$MKCL" -norc \
  -eval '(setf compiler::*cc-flags* (concatenate (quote string) compiler::*cc-flags* " -std=gnu17"))' \
  -load FILE -eval '(mk-ext:quit :exit-code 1)'
note "MKCL $(nix-instantiate --eval --raw "$NIXPKGS" -A mkcl.version) ($MKCL_OUT, from the nixpkgs-unstable binary cache; MKCL publishes no binaries)"

# Gentoo configuration scope

## Required upstream review

- Before adding, changing or reviewing **any** Nix module (including host and user profiles), read the relevant local upstream modules, their imports and the helpers that determine the behavior. Check each applicable upstream:
  - **nixpkgs** (`~/nixpkgs`): module evaluation and option semantics for all targets; NixOS modules for native Linux.
  - **Home Manager** (`~/home-manager`): host integration and per-user configuration on Linux and Darwin. Trace `nixos/common.nix`, the relevant platform wrapper and the user modules and helpers involved.
  - **nix-darwin** (`~/nix-darwin`): Darwin host interfaces, system services and activation. For Darwin user features, compare Home Manager's user implementation with the corresponding nix-darwin system behavior; do not conflate their scopes.
- Start at the paths above or sibling checkouts. For each pinned input, `flake.lock` is authoritative. If the checkout differs, inspect the locked Git tree or the input's Nix store source. For an unpinned upstream, record the revision reviewed and use it only as a reference until pinned. If required sources are unavailable, stop and ask for them.
- Follow upstream module layout, module classes and arguments, option names, types, defaults, merge priorities and enable/disable semantics. Reuse declarations and implementations where possible. For Gentoo-only features such as `portage`, inspect the closest upstream pattern and the native consumer. Explain necessary differences in code and cover them with focused tests. Do not change a pin just to match a local checkout.

## Gentoo adapters

- This is a Gentoo overlay, not a NixOS distribution. Keep `gentooConfigurations.<host>.config.system.build.toplevel` as the deployable output. Portage owns packages and native executables.
- Register host modules in `modules/module-list.nix` and user modules in `modules/home/module-list.nix`. Prefer ordinary modules and targeted overrides. Use interface-only imports when upstream configuration would build or install NixOS or nix-darwin components, manage packages or take over activation. Keep unrelated defaults lazy; do not evaluate all of `config` or add dummy packages for unused branches.
- Preserve upstream option declarations and imports by default. Select what to implement in the Gentoo adapter's `config`, not by maintaining an allowlist of declarations. Do not exclude or reject an option just because it has no Gentoo implementation. Make targeted exceptions only for actual conflicts with Gentoo integration.
- Only options consumed by a Gentoo adapter are supported. A declared option may have no effect on the deployed system. Test the enabled and disabled paths and the resulting Gentoo files, not the entire upstream option tree.
- For UKI boot, support `boot.kernelParams`, configuration-only `boot.kernelPatches` (`patch = null`, `structuredExtraConfig`), and systemd-boot on `/efi`. Stage kernel inputs before `emerge`. Gentoo builds the kernel and UKIs; do not generate NixOS boot entries or an initrd. Resolve the target's PARTUUID during activation, never during evaluation.
- Stage native Portage configuration after the initial repository sync and before `eselect` or `emerge`. Keep the Nix-free bootstrap in `profiles/triplet/portage/` compatible with plain burns and both Prefix profiles.
- Keep host policy in `profiles/iglu/<host>/`. Never place credentials or runtime probe results in the Nix store. Preserve local edits for `dispatch-conf`.
- Test with `nix flake check` and `python3 -B -m unittest discover -s tests`. Use disposable roots and homes. Stub mount, EFI and platform activation operations. Never test by switching the live system or home, changing firmware variables or macOS preferences, or running a real burn.

## Home and platform boundaries

- Select modules for the declared target, not the evaluation machine. Native Linux owns the system output. Linux and Darwin Prefix must not import NixOS or nix-darwin system activation. A Darwin user configuration is not a nix-darwin host.
- Keep `home-manager.users` as Home Manager submodules. Project `homeConfigurations` from evaluated users, not a second host evaluation. Keep reusable user policy in `profiles/superego/<user>/` and host-specific choices in `profiles/iglu/<host>/`.
- Test the affected native and Prefix paths, including an empty user set, user isolation and the resulting home files. A home-only edit must not change the native system derivation. Distinguish cross-platform evaluation from a build or activation on that platform.

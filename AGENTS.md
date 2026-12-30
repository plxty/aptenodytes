# Gentoo configuration scope

## Required nixpkgs review

- Local nixpkgs sources are required. Before adding, changing or reviewing **any** Nix module (including host profiles), read the relevant upstream module, its imports and the helpers that determine the behavior being changed. Start at `~/nixpkgs`; use the revision locked in `flake.lock` as the authority. If the checkout differs, inspect the locked Git tree or the flake input's source in the Nix store. If the relevant source is unavailable, stop and ask for it.
- Follow upstream module layout, option names, types, defaults, merge priorities and enable/disable semantics. Reuse declarations and implementations where possible. For Gentoo-only features such as `portage`, inspect the closest upstream pattern and the native consumer. Explain necessary differences in code and cover them with focused tests. Do not change the pin just to match a local checkout.

## Gentoo adapters

- This is a Gentoo overlay, not a NixOS distribution. Keep `gentooConfigurations.<host>.config.system.build.toplevel` as the deployable output. Portage owns packages and native executables.
- Register upstream modules in `modules/module-list.nix`. Prefer ordinary modules and targeted overrides. Use the interface-only list when upstream configuration would build or install NixOS components. Keep unrelated defaults lazy; do not evaluate all of `config` or add dummy packages for unused branches.
- Preserve upstream option declarations and imports by default. Select what to implement in the Gentoo adapter's `config`, not by maintaining an allowlist of declarations. Do not exclude or reject an option just because it has no Gentoo implementation. Make targeted exceptions only for actual conflicts with Gentoo integration.
- Only options consumed by a Gentoo adapter are supported. A declared option may have no effect on the deployed system. Test the enabled and disabled paths and the resulting Gentoo files, not the entire upstream option tree.
- For UKI boot, support `boot.kernelParams`, configuration-only `boot.kernelPatches` (`patch = null`, `structuredExtraConfig`), and systemd-boot on `/efi`. Stage kernel inputs before `emerge`. Gentoo builds the kernel and UKIs; do not generate NixOS boot entries or an initrd. Resolve the target's PARTUUID during activation, never during evaluation.
- Stage native Portage configuration after the initial repository sync and before `eselect` or `emerge`. Keep the Nix-free bootstrap in `profiles/triplet/portage/` compatible with plain burns and both Prefix profiles.
- Keep host policy in `profiles/iglu/<host>/`. Never place credentials or runtime probe results in the Nix store. Preserve local edits for `dispatch-conf`.
- Test with `nix flake check` and `python3 -B -m unittest discover -s tests`. Use disposable roots and stub mount/EFI operations. Never test by switching the live system, changing firmware variables, or running a real burn.

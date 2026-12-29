# Gentoo configuration scope

- This is a Gentoo overlay, not a NixOS distribution. Keep `gentooConfigurations.<host>.config.system.build.toplevel` as the deployable output. Portage owns packages and native executables.
- Register upstream modules in `modules/module-list.nix`. Prefer ordinary modules and targeted overrides. Use the interface-only list when upstream configuration would build or install NixOS components. Keep unrelated defaults lazy; do not evaluate all of `config` or add dummy packages for unused branches.
- Only options consumed by a Gentoo adapter are supported. An upstream declaration alone does not implement a feature. Test the enabled and disabled paths and the resulting Gentoo files, not the entire upstream option tree.
- For UKI boot, support `boot.kernelParams`, configuration-only `boot.kernelPatches` (`patch = null`, `structuredExtraConfig`), and systemd-boot on `/efi`. Stage kernel inputs before `emerge`. Gentoo builds the kernel and UKIs; do not generate NixOS boot entries or an initrd. Resolve the target's PARTUUID during activation, never during evaluation.
- Keep host policy in `profiles/iglu/<host>/`. Never place credentials or runtime probe results in the Nix store. Preserve local edits for `dispatch-conf`.
- Test with `nix flake check` and `python3 -B -m unittest discover -s tests`. Use disposable roots and stub mount/EFI operations. Never test by switching the live system, changing firmware variables, or running a real burn.

# The released versions whose docs are published next to those of the current
# branch, newest first. One entry per minor version, published at
# https://nix-community.github.io/crate2nix/<version>/. `rev` is the latest
# patch release of it (or a later commit with fixes of its docs).
#
# Only the content (docs/src/content/docs) comes from there, the rest of the
# site from the current branch. See RELEASE.md for when to change this.
[
  {
    version = "0.16";
    rev = "2142ab1db448fa8a42d1aa1166ecb425c2ba52e6"; # 0.16.0
    hash = "sha256-PAZu7Ft0SDIhsaoAoWpRIohfYzn3genSGt8fFCPzXDk=";
  }
  {
    version = "0.15";
    rev = "0c068a18b73dea54b47457c71a133f958e0cdb64"; # branch docs/0.15
    hash = "sha256-ysEhTnAPXlL/YItUaHrV7+76XnL9ZCn9dMOByB4Zygg=";
  }
]

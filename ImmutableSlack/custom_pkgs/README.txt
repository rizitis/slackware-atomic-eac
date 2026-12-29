Packages (.txz, .tgz) in this folder are installed into the image,
inside the image chroot, after the Slackware packages.

users.sh (optional): groupadd/useradd lines for users and groups these
packages need (names and UID/GID from the SBo README). It runs with
bash -e inside the image before the packages, and the build stops if it
fails. Write each line so it can run again, for example:

  grep -q '^foo:' /etc/group || groupadd -g 280 foo
  grep -q '^foo:' /etc/passwd || useradd -u 280 -g foo -d /var/lib/foo -s /bin/false foo
  usermod -aG foo "$DEFAULT_USER"

See README.md, "Extra packages".

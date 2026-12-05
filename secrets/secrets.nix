let
  loki = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBFOI6pZqWnvS+ePkQkvaKNnzs1sgsXldEcLiWZ/T99t root@loki";
  freia = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFYZmwM5fljuQF2JpA/pPMmFI26wiYJP/+Ka1HIIELTF root@freia";
  brian-rpi = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMGIv1p1KOjnR2ctp2zkRmPSOZ1gTVIf1CrYckOsAWnV root@brian-rpi";
in
{
  "gpg_passphrase.age".publicKeys = [
    freia
  ];
  "pmp_key.age".publicKeys = [
    loki
    freia
  ];
  "wg-home-key.age".publicKeys = [
    freia
  ];
  "wg-home-psk.age".publicKeys = [
    freia
  ];
  "wg-endpoint.age".publicKeys = [
    freia
    brian-rpi
  ];
  "wg-brian-key.age".publicKeys = [
    brian-rpi
  ];
  "wg-brian-psk.age".publicKeys = [
    brian-rpi
  ];
  "namecheap-api.age".publicKeys = [
    loki
    freia
  ];
}

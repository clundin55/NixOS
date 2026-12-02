# Shared sshd policy: public-key authentication only, on every host.
{ ... }:
{
  services.openssh = {
    enable = true;
    settings = {
      AuthenticationMethods = "publickey";
      PubkeyAuthentication = true;
      PasswordAuthentication = false;
      # With UsePAM, keyboard-interactive still prompts for the PAM password.
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
}

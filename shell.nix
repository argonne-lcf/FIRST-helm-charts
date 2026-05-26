with import <nixpkgs> { };
mkShell {
  packages = [
    kubectl
    kubelogin-oidc
    kubernetes-helm
  ];
}

# vim: ts=2:sw=2:expandtab:

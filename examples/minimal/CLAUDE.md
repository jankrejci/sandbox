# Example project

This project shows the smallest use of the sandbox framework. Its
`flake.nix` imports the module and sets the project facts.

## Verify

```
nix fmt           # run the formatters
nix run .#gate    # every check and the commit lint
```

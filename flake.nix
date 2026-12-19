{
  description = "AkironVim — Neovim configuration flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    akpkgs = {
      url = "github:pomeluce/nixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      flake-parts,
      home-manager,
      akpkgs,
      fenix,
      ...
    }:
    let
      mkPackageGroups =
        pkgs: system: with pkgs; {
          core = [
            bat
            curl
            fd
            fzf
            imagemagick
            ripgrep
            stdenv.cc
            translate-shell
            tree-sitter
            unzip
            luajitPackages.jsregexp
            luajitPackages.tomlua
          ]
          ++ pkgs.lib.optionals stdenv.hostPlatform.isLinux [ wl-clipboard ];

          lsp = [
            bash-language-server
            clang-tools
            cmake-language-server
            copilot-language-server
            docker-language-server
            dockerfile-language-server
            emmet-language-server
            jdt-language-server
            kotlin-language-server
            lemminx
            lombok
            lua-language-server
            marksman
            nixd
            rust-analyzer
            tailwindcss-language-server
            taplo
            ty
            typescript-language-server
            vscode-langservers-extracted
            vue-language-server
            yaml-language-server
          ];

          dap = [
            gdb
            vscode-extensions.ms-vscode.cpptools
            vscode-extensions.vadimcn.vscode-lldb.adapter
            vscode-extensions.vscjava.vscode-java-debug
            vscode-extensions.vscjava.vscode-java-test
            vscode-js-debug
            vscode-extensions.firefox-devtools.vscode-firefox-debug
          ];

          formatters = [
            beautysh
            cbfmt
            dockerfmt
            google-java-format
            libxml2
            nixfmt
            nufmt
            prettierd
            ruff
            fenix.packages.${system}.latest.rustfmt
            shfmt
            sqlfluff
            stylua
          ];

          tools = [
            grpcurl
            nodejs
            websocat
          ];
        };
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      flake.homeManagerModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.akvim;
          groups = mkPackageGroups pkgs pkgs.stdenv.hostPlatform.system;
          defaultPackages =
            groups.core
            ++ lib.optionals cfg.features.lsp.enable groups.lsp
            ++ lib.optionals cfg.features.dap.enable groups.dap
            ++ lib.optionals cfg.features.formatters.enable groups.formatters
            ++ lib.optionals (cfg.profile == "full") groups.tools;
          getPname = p: p.pname or (builtins.head (lib.splitString "-" (lib.getName p)));
          extraPnames = map getPname cfg.extraPackages;
          filteredDefaults = lib.filter (p: !builtins.elem (getPname p) extraPnames) defaultPackages;
        in
        {
          options.programs.akvim = {
            enable = lib.mkEnableOption "AkironVim Neovim configuration";

            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
              defaultText = lib.literalExpression "inputs.akvim.packages.\${pkgs.stdenv.hostPlatform.system}.default";
              description = "The akiron-vim package to link into the Home Manager configuration directory.";
            };

            configDir = lib.mkOption {
              type = lib.types.str;
              default = "akvim";
              example = "akvim";
              description = "Path relative to ~/.config where akvim is linked (used as NVIM_APPNAME).";
            };

            extraPackages = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              default = [ ];
              example = lib.literalExpression "with pkgs; [ lazygit ]";
              description = "Additional packages to append to the default Neovim dependency list.";
            };

            defaultEditor = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Set EDITOR and VISUAL to akvim (AkironVim).";
            };

            profile = lib.mkOption {
              type = lib.types.enum [
                "full"
                "minimal"
              ];
              default = "full";
              description = "Dependency profile preset ('full' includes LSP/DAP/formatters and dev tools; 'minimal' keeps only core tools and C compiler).";
            };

            features = lib.mkOption {
              type = lib.types.submodule {
                options = {
                  lsp.enable = lib.mkOption {
                    type = lib.types.bool;
                    default = cfg.profile == "full";
                    description = "Include bundled LSP servers and Lombok runtime.";
                  };
                  dap.enable = lib.mkOption {
                    type = lib.types.bool;
                    default = cfg.profile == "full";
                    description = "Include bundled DAP debuggers and VSCode debug adapters.";
                  };
                  formatters.enable = lib.mkOption {
                    type = lib.types.bool;
                    default = cfg.profile == "full";
                    description = "Include bundled code formatters.";
                  };
                };
              };
              default = { };
              description = "Fine-grained runtime dependency feature toggles (defaulting from programs.akvim.profile), synced to both Nix packages and settings.toml [features].";
            };

            settings = lib.mkOption {
              type = lib.types.submodule {
                options = {
                  mason = lib.mkOption {
                    type = lib.types.submodule {
                      options.enable = lib.mkOption {
                        type = lib.types.bool;
                        default = false;
                        description = "Enable Mason for non-NixOS systems.";
                      };
                    };
                    default = { };
                    description = "Mason package manager settings.";
                  };

                  session = lib.mkOption {
                    type = lib.types.submodule {
                      options = {
                        projects = lib.mkOption {
                          type = lib.types.listOf lib.types.str;
                          default = [ ];
                          description = "neovim-project project paths.";
                        };
                        ignore_dir = lib.mkOption {
                          type = lib.types.listOf lib.types.str;
                          default = [ ];
                          description = "Directories to ignore during session auto-save.";
                        };
                      };
                    };
                    default = { };
                    description = "Session management settings.";
                  };

                  database = lib.mkOption {
                    type = lib.types.submodule {
                      options.query_location = lib.mkOption {
                        type = lib.types.nullOr lib.types.str;
                        default = null;
                        example = "~/devspace/code/sql/dadbod-queries";
                        description = "Directory for persistent DBUI query buffers; uses Neovim's data directory when unset.";
                      };
                    };
                    default = { };
                    description = "Database integration settings.";
                  };

                  lsp = lib.mkOption {
                    type = lib.types.submodule {
                      options.jdtls = lib.mkOption {
                        type = lib.types.submodule {
                          options = {
                            maven = lib.mkOption {
                              type = lib.types.submodule {
                                options = {
                                  userSettings = lib.mkOption {
                                    type = lib.types.nullOr lib.types.str;
                                    default = null;
                                    description = "Path to Maven user settings.xml.";
                                  };
                                  globalSettings = lib.mkOption {
                                    type = lib.types.nullOr lib.types.str;
                                    default = null;
                                    description = "Path to Maven global settings.xml.";
                                  };
                                };
                              };
                              default = { };
                            };
                            runtimes = lib.mkOption {
                              type = lib.types.listOf (
                                lib.types.submodule {
                                  options = {
                                    name = lib.mkOption {
                                      type = lib.types.str;
                                      description = "JavaSE runtime name (e.g. JavaSE-21).";
                                    };
                                    path = lib.mkOption {
                                      type = lib.types.str;
                                      description = "JDK installation path.";
                                    };
                                    default = lib.mkOption {
                                      type = lib.types.nullOr lib.types.bool;
                                      default = null;
                                      description = "Whether this is the default runtime.";
                                    };
                                  };
                                }
                              );
                              default = [ ];
                              description = "Java runtime configurations for jdtls.";
                            };
                          };
                        };
                        default = { };
                      };
                    };
                    default = { };
                    description = "LSP settings (primarily jdtls).";
                  };

                  header = lib.mkOption {
                    type = lib.types.submodule {
                      options = {
                        env = lib.mkOption {
                          type = lib.types.attrsOf lib.types.str;
                          default = { };
                          description = "Placeholder variable overrides for header templates (e.g. { USER = \"name\"; }), taking precedence over environment variables.";
                        };
                        tmpl = lib.mkOption {
                          type = lib.types.attrsOf lib.types.str;
                          default = { };
                          example = lib.literalExpression ''
                            {
                              python = "#!/usr/bin/env python3\n# author: {USER}";
                            }
                          '';
                          description = "Custom header templates keyed by language (e.g. python, lua).";
                        };
                      };
                    };
                    default = { };
                    description = "File header templates (`tmpl`) and placeholder variable overrides (`env`).";
                  };

                  file = lib.mkOption {
                    type = lib.types.submodule {
                      options.run_cmd = lib.mkOption {
                        type = lib.types.attrsOf lib.types.str;
                        default = { };
                        example = lib.literalExpression ''{ "python" = "python3 %"; }'';
                        description = "Run commands keyed by file extension.";
                      };
                    };
                    default = { };
                    description = "File-type run command mappings.";
                  };

                  theme = lib.mkOption {
                    type = lib.types.submodule {
                      options = {
                        filter = lib.mkOption {
                          type = lib.types.enum [
                            "default"
                            "machine"
                            "octagon"
                            "ristretto"
                            "spectrum"
                            "classic"
                            "light"
                            "sun"
                          ];
                          default = "ristretto";
                          description = "Monokai Pro colorscheme filter.";
                        };
                        transparent = lib.mkOption {
                          type = lib.types.bool;
                          default = true;
                          description = "Enable transparent background for dark filters.";
                        };
                        transparent_light = lib.mkOption {
                          type = lib.types.bool;
                          default = false;
                          description = "Enable transparent background for light filters.";
                        };
                      };
                    };
                    default = { };
                    description = "Monokai Pro theme settings.";
                  };

                  treesitter = lib.mkOption {
                    type = lib.types.submodule {
                      options.ensure_installed = lib.mkOption {
                        type = lib.types.nullOr (lib.types.listOf lib.types.str);
                        default = if cfg.profile == "minimal" then [ ] else null;
                        description = "Treesitter parsers to ensure installed at startup (null uses AkironVim defaults; [] compiles parsers on demand).";
                      };
                    };
                    default = { };
                    description = "Treesitter settings.";
                  };
                };
              };
              default = { };
              description = "AkironVim settings (serialized to settings.toml).";
            };

            env = lib.mkOption {
              type = lib.types.submodule {
                options = {
                  JAVA_LOMBOK = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default = if cfg.features.lsp.enable then "${pkgs.lombok}/share/java/lombok.jar" else null;
                    description = "Lombok jar path (JAVA_LOMBOK env var).";
                  };
                  VSC_JAVA_DEBUG = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default =
                      if cfg.features.dap.enable then
                        "${pkgs.vscode-extensions.vscjava.vscode-java-debug}/share/vscode/extensions/vscjava.vscode-java-debug"
                      else
                        null;
                    description = "vscode-java-debug extension path.";
                  };
                  VSC_JAVA_TEST = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default =
                      if cfg.features.dap.enable then
                        "${pkgs.vscode-extensions.vscjava.vscode-java-test}/share/vscode/extensions/vscjava.vscode-java-test"
                      else
                        null;
                    description = "vscode-java-test extension path.";
                  };
                  VSC_CPPTOOLS_DEBUG = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default =
                      if cfg.features.dap.enable then
                        "${pkgs.vscode-extensions.ms-vscode.cpptools}/share/vscode/extensions/ms-vscode.cpptools"
                      else
                        null;
                    description = "vscode-cpptools extension path.";
                  };
                  VSC_FIREFOX_DEBUG = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default =
                      if cfg.features.dap.enable then
                        "${pkgs.vscode-extensions.firefox-devtools.vscode-firefox-debug}/share/vscode/extensions/firefox-devtools.vscode-firefox-debug"
                      else
                        null;
                    description = "vscode-firefox-debug extension path.";
                  };
                };
              };
              default = { };
              description = "Environment variables for AkironVim integrations.";
            };
          };

          config = lib.mkIf cfg.enable {
            # ── 1. Clean up old config (migration from dir symlink to individual files) ──
            home.activation.cleanOldAkironVimConfig = lib.hm.dag.entryBefore [ "linkGeneration" ] ''
              rm -rf "$HOME/.config/${cfg.configDir}"
            '';

            # ── 2. Symlink config files individually (dir stays writable for lock file) ──
            xdg.configFile =
              let
                # Recursively filter null values to avoid null in TOML
                filterNulls =
                  val:
                  if lib.isAttrs val then
                    lib.filterAttrs (_: v: v != null) (lib.mapAttrs (_: filterNulls) val)
                  else if lib.isList val then
                    map (v: if lib.isAttrs v then filterNulls v else v) val
                  else
                    val;
                cleanSettings = filterNulls cfg.settings;
                effectiveSettings = cleanSettings // {
                  features = {
                    lsp = cfg.features.lsp.enable;
                    dap = cfg.features.dap.enable;
                    formatters = cfg.features.formatters.enable;
                  };
                };
                settingsFile = (pkgs.formats.toml { }).generate "settings.toml" effectiveSettings;
              in
              lib.mkMerge [
                {
                  "${cfg.configDir}/init.lua".source = "${cfg.package}/init.lua";
                  "${cfg.configDir}/lua".source = "${cfg.package}/lua";
                  "${cfg.configDir}/colors".source = "${cfg.package}/colors";
                  "${cfg.configDir}/after".source = "${cfg.package}/after";
                  "${cfg.configDir}/snippets".source = "${cfg.package}/snippets";
                  "${cfg.configDir}/types".source = "${cfg.package}/types";
                  "${cfg.configDir}/settings.toml".source = settingsFile;
                }
              ];

            # ── 3. Writable lock file (dir is real, not symlinked to store) ──
            home.activation.copyAkironVimLock = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
              cp --no-preserve=mode ${./nvim-pack-lock.json} "$HOME/.config/${cfg.configDir}/nvim-pack-lock.json"
              chmod u+w "$HOME/.config/${cfg.configDir}/nvim-pack-lock.json"
            '';

            # ── 4. Custom nixpkgs overlay ──
            nixpkgs.overlays = [ akpkgs.overlays.default ];

            # ── 5. Wrapped Neovim (avoids init.lua generation) ──
            home.packages =
              let
                wrappedNeovim =
                  (pkgs.wrapNeovimUnstable pkgs.neovim-unwrapped {
                    wrapRc = false;
                    extraLuaPackages = ps: [
                      ps.tomlua
                    ];
                    wrapperArgs =
                      lib.optionals (cfg.extraPackages ++ filteredDefaults != [ ]) [
                        "--suffix"
                        "PATH"
                        ":"
                        (lib.makeBinPath (cfg.extraPackages ++ filteredDefaults))
                      ]
                      ++ [
                        # wrapRc = false skips the generated Lua dependency paths.
                        "--suffix"
                        "LUA_CPATH"
                        ";"
                        "${pkgs.luajitPackages.tomlua}/lib/lua/5.1/?.so"
                      ];
                  }).overrideAttrs
                    (old: {
                      postBuild =
                        (old.postBuild or "")
                        + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''

                          for desktop in "$out"/share/applications/*.desktop; do
                            [ -f "$desktop" ] && [ ! -L "$desktop" ] || continue
                            substituteInPlace "$desktop" --replace-quiet 'Name=Neovim wrapper' 'Name=Neovim'
                          done
                        '';
                    });

                akvimBin = pkgs.writeShellScriptBin "akvim" ''
                  export NVIM_APPNAME=${cfg.configDir}
                  exec nvim "$@"
                '';

                akvimDesktop = pkgs.runCommand "akvim-desktop" { } ''
                  install -Dm644 ${./assets/akvim.png} "$out/share/icons/hicolor/128x128/apps/akvim.png"

                  if [ -f "${pkgs.neovim-unwrapped}/share/applications/org.neovim.nvim.desktop" ]; then
                    neovimDesktop="${pkgs.neovim-unwrapped}/share/applications/org.neovim.nvim.desktop"
                  elif [ -f "${pkgs.neovim-unwrapped}/share/applications/nvim.desktop" ]; then
                    neovimDesktop="${pkgs.neovim-unwrapped}/share/applications/nvim.desktop"
                  else
                    echo "No Neovim desktop entry found in ${pkgs.neovim-unwrapped}/share/applications" >&2
                    exit 1
                  fi

                  mkdir -p "$out/share/applications"
                  substitute "$neovimDesktop" "$out/share/applications/akvim.desktop" \
                    --replace-fail 'Name=Neovim' 'Name=Akiron Nvim' \
                    --replace-fail 'TryExec=nvim' 'TryExec=akvim' \
                    --replace-fail 'Exec=nvim %F' 'Exec=akvim %F' \
                    --replace-fail 'Icon=nvim' 'Icon=akvim'
                '';
              in
              [
                wrappedNeovim
                akvimBin
              ]
              ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ akvimDesktop ];

            # ── 6. Environment variables ──
            home.sessionVariables = lib.mkMerge [
              (lib.mkIf cfg.defaultEditor {
                EDITOR = "akvim";
                VISUAL = "akvim";
              })
              (lib.filterAttrs (_: v: v != null) {
                JAVA_LOMBOK = cfg.env.JAVA_LOMBOK;
                VSC_JAVA_DEBUG = cfg.env.VSC_JAVA_DEBUG;
                VSC_JAVA_TEST = cfg.env.VSC_JAVA_TEST;
                VSC_CPPTOOLS_DEBUG = cfg.env.VSC_CPPTOOLS_DEBUG;
                VSC_FIREFOX_DEBUG = cfg.env.VSC_FIREFOX_DEBUG;
              })
            ];
          };

        };

      perSystem =
        { pkgs, system, ... }:
        let
          pkgs' = pkgs.extend akpkgs.overlays.default;
          akvimPackage = pkgs.stdenvNoCC.mkDerivation {
            pname = "akiron-vim";
            version = "2026.12.13";
            src = self;

            dontConfigure = true;
            dontBuild = true;

            installPhase = ''
              runHook preInstall

              mkdir -p $out
              cp -R init.lua lua colors after snippets types $out/

              runHook postInstall
            '';
          };
        in
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };

          packages.default = akvimPackage;

          devShells.default =
            let
              groups = mkPackageGroups pkgs' system;
            in
            pkgs'.mkShell {
              packages =
                groups.core
                ++ groups.lsp
                ++ groups.dap
                ++ groups.formatters
                ++ groups.tools
                ++ [
                  pkgs'.luajitPackages.luarocks
                  pkgs.nix
                  pkgs.home-manager
                ];

              shellHook = ''
                unset NVIM_APPNAME
                export LUA_CPATH="${pkgs'.luajitPackages.tomlua}/lib/lua/5.1/?.so;$LUA_CPATH"
                if [ -z "$AKVIM_DEV_LINKED" ]; then
                  export AKVIM_DEV_LINKED=1
                  if [ -d ~/.config/nvim ] && [ ! -L ~/.config/nvim ]; then
                    echo "WARNING: ~/.config/nvim is a real directory, not linking."
                  else
                    ln -sfn "$PWD" ~/.config/nvim
                    echo " repo linked to ~/.config/nvim"
                  fi
                fi
                echo "AkironVim dev environment"
                echo "  nvim -> uses repo files directly (for dev/debug)"
                echo "  akvim -> flake-managed (~/.config/akvim/)"
              '';
            };

          checks =
            let
              homeManagerMinimal =
                (home-manager.lib.homeManagerConfiguration {
                  inherit pkgs;
                  modules = [
                    self.homeManagerModules.default
                    {
                      home.username = "akiron-vim-minimal-test";
                      home.homeDirectory = "/home/akiron-vim-minimal-test";
                      home.stateVersion = "26.11";

                      programs.akvim = {
                        enable = true;
                        profile = "minimal";
                      };
                    }
                  ];
                }).activationPackage;
            in
            {
              package-build = pkgs.runCommand "akiron-vim-package-build-check" { } ''
                test -f ${akvimPackage}/init.lua
                test -d ${akvimPackage}/lua
                test -d ${akvimPackage}/colors
                test -d ${akvimPackage}/after
                test -d ${akvimPackage}/snippets
                test -d ${akvimPackage}/types
                touch $out
              '';

              home-manager-module =
                (home-manager.lib.homeManagerConfiguration {
                  inherit pkgs;
                  modules = [
                    self.homeManagerModules.default
                    {
                      home.username = "akiron-vim-test";
                      home.homeDirectory = "/home/akiron-vim-test";
                      home.stateVersion = "26.11";

                      programs.akvim.enable = true;
                    }
                  ];
                }).activationPackage;

              home-manager-module-minimal = homeManagerMinimal;
            }
            // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
              desktop-entries = pkgs.runCommand "akiron-vim-desktop-entries-check" { } ''
                apps="${homeManagerMinimal}/home-path/share/applications"
                icon="${homeManagerMinimal}/home-path/share/icons/hicolor/128x128/apps/akvim.png"

                if [ -f "$apps/org.neovim.nvim.desktop" ]; then
                  neovimDesktop="$apps/org.neovim.nvim.desktop"
                else
                  neovimDesktop="$apps/nvim.desktop"
                fi

                test -f "$neovimDesktop"
                grep -qx 'Name=Neovim' "$neovimDesktop"
                ! grep -q 'Name=Neovim wrapper' "$neovimDesktop"

                akvimDesktop="$apps/akvim.desktop"
                test -f "$akvimDesktop"
                grep -qx 'Name=Akiron Nvim' "$akvimDesktop"
                grep -qx 'TryExec=akvim' "$akvimDesktop"
                grep -qx 'Exec=akvim %F' "$akvimDesktop"
                grep -qx 'Icon=akvim' "$akvimDesktop"

                diff -u \
                  <(sed -e 's/^Name=Neovim$/Name=Akiron Nvim/' \
                        -e 's/^TryExec=nvim$/TryExec=akvim/' \
                        -e 's/^Exec=nvim %F$/Exec=akvim %F/' \
                        -e 's/^Icon=nvim$/Icon=akvim/' "$neovimDesktop") \
                  "$akvimDesktop"

                test -f "$icon"
                cmp -s ${./assets/akvim.png} "$icon"

                touch "$out"
              '';
            };
        };
    };
}

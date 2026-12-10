{
  inputs,
  userConfig,
  hostConfig,
  lib,
  ...
}:

let
  inherit (builtins)
    isList
    isAttrs
    concatLists
    genList
    attrValues
    mapAttrs
    listToAttrs
    concatStringsSep
    concatMap
    filter
    ;

  inherit (lib) toList attrsToList;

  lastChar =
    str: builtins.substring ((builtins.stringLength str) - 1) (builtins.stringLength str) str;

  luaValue = lib.generators.toLua { multiline = false; };
  luaInline = lib.generators.mkLuaInline;

  #  MY ORIGINAL BINDS
  # regularbinds = [
  #   "$mod SHIFT, Left, hy3:movewindow, l"
  #   "$mod SHIFT, Right, hy3:movewindow, r"
  #   "$mod SHIFT, Up, hy3:movewindow, u"
  #   "$mod SHIFT, Down, hy3:movewindow, d"
  #   "$mod, Left, hy3:movefocus, l"
  #   "$mod, Right, hy3:movefocus, r"
  #   "$mod, Up, hy3:movefocus, u"
  #   "$mod, Down, hy3:movefocus, d"
  #   "$mod, X, hy3:makegroup, h"
  #   "$mod SHIFT, X, hy3:makegroup, v"
  #   "$mod, F, exec, ${userConfig.programs.browser.pname}"
  #   "$mod, M, exit"
  #   "$mod, T, exec, ${userConfig.programs.terminal.pname}"
  #   "$mod, Q, killactive"
  #   "$mod, L, exec, noctalia msg session lock"
  #   "$mod, escape, exec, noctalia msg panel-toggle session"
  #   "ALT, space, exec, noctalia msg panel-toggle launcher"
  #   ", Print, exec, grimblast copy area"
  #   "$mod SHIFT, S, exec, grim -g \"$(slurp)\"  - | tee >(stash store) >(satty -f -)"
  #   "SUPER_SHIFT, C, exec, kitten panel --lines=20 --columns=100 --layer=overlay --edge=center-sized --focus-policy=on-demand -- stash list"
  #   ", F1, togglespecialworkspace, E"
  # ]
  # ++ (
  #   # workspaces
  #   # binds $mod + [shift +] {1..10} to [move to] workspace {1..10}
  #   builtins.concatLists (
  #     builtins.genList (x: [
  #       "$mod, ${lastChar (toString (x + 1))}, workspace, ${toString (x + 1)}"
  #       "$mod SHIFT, ${lastChar (toString (x + 1))}, movetoworkspace, ${toString (x + 1)}"
  #     ]) 10
  #   )
  # );

  mkLuaBind =
    {
      keys,
      action,
      opts ? { },
    }:
    {
      _args = [
        (builtins.concatStringsSep " + " keys)
        (luaInline action)
        opts
      ];
    };

  # mkKeys = v: v // { _type = "keys"; };

  keymap =
    let
      mkKey =
        keys:
        {
          action,
          opts ? { },
          ...
        }:
        {
          type = "keybind";
          inherit action opts;
          keys = if isList keys then keys else [ keys ];
        };

      mkKeys =
        mappings:
        concatLists (
          attrValues (
            mapAttrs (
              key: binding:
              if isList binding then
                map (
                  { type, ... }@mapping:
                  mapping
                  // (
                    if type == "keybind" then
                      {
                        keys = [ key ] ++ mapping.keys;
                      }
                    else
                      { }
                  )
                ) binding
              else
                assert isAttrs binding;
                [
                  (mkKey key binding)
                ]
            ) mappings
          )
        );

      mkKeymap' =
        mappings:
        let
          filterT = type: m: m.type == type;
          fkeybinds = filterT "keybind";
          fsubmaps = filterT "submap";

          submaps' = map (submap: {
            inherit (submap) name;
            value = mkKeymap' submap.mapping;
          }) (filter fsubmaps mappings);

          extra = builtins.foldl' (
            acc:
            { name, value }:
            acc
            // {
              "${name}" = (acc."${name}" or [ ]) ++ [ value ];
            }
          ) { } (concatMap (sm: filter ({ name, ... }: name != "binds") (attrsToList sm.value)) submaps');
        in
        extra
        // {
          binds = map (b: mkLuaBind (removeAttrs b [ "type" ])) (filter fkeybinds mappings);
          submaps = listToAttrs (
            map ({ name, value }: {
              inherit name;
              value.binds = value.binds;
            }) submaps'
          );
        };

      mkKeymap = mappings: mkKeymap' (mkKeys mappings);

      hBind =
        action:
        if isAttrs action then
          action
        else
          {
            inherit action;
            opts = { };
          };
      hCall =
        fn:
        hBind "${fn}()"
        // {
          __functor =
            self: args:
            let
              compArgs = concatStringsSep ", " (toList args);
            in
            hBind "${fn}(${compArgs})";

        };

      hCallv =
        fn:
        let
          base = hCall fn;
        in
        base
        // {
          __functor = self: args: base (map luaValue (toList args));
        };

      hDsp = dsp: hCallv "hl.dsp.${dsp}";

      hExec = hDsp "exec_cmd";

      hSubmap = hDsp "submap";

      hBindli =
        action:
        hBind action
        // {
          opts = {
            locked = true;
            ignore_mods = true;
          };
        };

      hBindm =
        action:
        hBind action
        // {
          opts = {
            mouse = true;
          };
        };

      mkSubmap = name: submap: [
        (mkKey [ ] (hSubmap name))
        {
          type = "submap";
          mapping = submap;
          inherit name;
        }
      ];

      genVariants =
        variants: gen:
        let
          get = builtins.elemAt variants;
          len = builtins.length variants;
        in
        concatLists (genList (i: gen (get i)) len);

      super_generated = genVariants [ false true ] (
        isShift:
        let
          wsKeys = genList (
            x:
            let
              ws = toString (x + 1);
              dsp = if isShift then "window.move" else "focus";
            in
            mkKey (lastChar ws) (hDsp "${dsp}" { workspace = ws; })

          ) 10;

          keys =
            (
              let
                move = if isShift then "window" else "focus";
              in
              mkKeys {
                Left = hCallv "hy3.move_${move}" "l";
                Right = hCallv "hy3.move_${move}" "r";
                Up = hCallv "hy3.move_${move}" "u";
                Down = hCallv "hy3.move_${move}" "d";
                X = hCallv "hy3.make_group" (if isShift then "v" else "h");
              }
            )
            ++ wsKeys;
        in
        if isShift then mkKeys { SHIFT = keys; } else keys
      );
    in
    mkKeymap {
      SUPER =
        (mkKeys {
          SHIFT = mkKeys {
            S = hExec "grim -g \"$(slurp)\" - | tee >(stash store) >(satty -f -)";
            C = hExec [
              "kitten panel --lines=20 --columns=100 --layer=overlay --edge=center-sized --focus-policy=on-demand -- stash list"
              { stay_focused = true; }
            ];
          };

          J = hDsp "window.float" {
            action = "toggle";
          };
          K = hDsp "window.fullscreen" { action = "toggle"; };

          F = hExec userConfig.programs.browser.pname;
          T = hExec userConfig.programs.terminal.pname;
          M = hDsp "exit";
          Q = hDsp "window.close";
          L = hExec "noctalia msg session lock";
          ESCAPE = hExec "noctalia msg panel-toggle session";

          "mouse:274" = hBindm (hDsp "window.drag");
          "mouse:272" = hBindm (hDsp "window.resize");
        })
        ++ super_generated;

      ALT = mkKeys {
        SPACE = (hExec "noctalia msg panel-toggle launcher");
      };

      "code:122" = hBindli (hExec "pamixer -d 5");
      "code:123" = hBindli (hExec "pamixer -i 5");
      "code:173" = hBindli (hExec "playerctl previous");
      "code:171" = hBindli (hExec "playerctl next");
      "code:172" = hBindli (hExec "playerctl play-pause");
      F1 = (hDsp "workspace.toggle_special" "E");

    };

  animate =
    leaf: speed: animation:
    animation
    // {
      inherit leaf speed;
      enabled = true;
    };
in
{
  wayland.windowManager.hyprland = {

    enable = hostConfig.desktops.hyprland.enable;

    package = hostConfig.pkgs.hyprland;
    # finalPackage = lib.mkForce null;
    portalPackage = null;

    plugins = [
      inputs.hy3.packages.x86_64-linux.hy3
    ];

    # conflicts with uwsm
    systemd.enable = false;

    configType = "lua";

    submaps = mapAttrs (_: v: { settings = v; }) keymap.submaps;

    settings = {
      hy3 = {
        _var = luaInline "hl.plugin.hy3";
      };
      bind = keymap.binds;

      on = {
        _args = [
          "hyprland.start"
          (luaInline ''
            function()
            ${lib.concatMapStrings (command: "  hl.exec_cmd(${luaValue command})\n") [
              "stash watch --persist"
              "hyprpaper"
              "noctalia --daemon"
              # "wl-clip-persist -c both"
            ]}
            end
          '')
        ];
      };

      window_rule = [
        {
          match.title = "HELLDIVERS™ 2";
          fullscreen = true;
        }
        {
          match.title = "Titanfall 2";
          fullscreen = true;
        }
        {
          match.class = "vesktop";
          workspace = "special:E silent";
        }
        {
          match.class = "discord";
          workspace = "special:E silent";
        }
        {
          match.title = "Little Zen";
          float = true;
          fullscreen = false;
          maximize = false;
        }
      ];

      config = {
        general = {
          layout = "hy3";
        };
        cursor = {
          no_hardware_cursors = false;
          use_cpu_buffer = true;
        };

        decoration = {
          rounding = 5;
          blur = {
            enabled = true;
            size = 5;
            passes = 1;
            vibrancy = 0.1696;
          };
        };

        input = {
          kb_options = "compose:ralt";
          kb_layout = "us";
          accel_profile = "flat";
        };
        debug.disable_logs = false;
        render.cm_auto_hdr = 0;
      };

      curve = {
        _args = [
          ("bla")
          {
            type = "bezier";
            points = [
              [
                0.05
                0.9
              ]
              [
                0.1
                1.05
              ]
            ];
          }
        ];
      };

      animation = [
        (animate "windows" 5 { bezier = "bla"; })
        (animate "windowsOut" 5 {
          bezier = "default";
          style = "popin 80%";
        })
        (animate "border" 5 { bezier = "default"; })
        (animate "borderangle" 8 { bezier = "default"; })
        (animate "fade" 7 { bezier = "default"; })
        (animate "workspaces" 6 { bezier = "default"; })
        (animate "specialWorkspace" 3 {
          bezier = "default";
          style = "slidevert";
        })
      ];

      env = builtins.attrValues (
        builtins.mapAttrs
          (k: v: {
            _args = [
              k
              v
            ];
          })
          {
            XDG_CACHE_DIR = "/home/usr/.cache/";
            XDG_CONFIG_HOME = "/home/usr/.config/";
            ELECTRON_OZONE_PLATFORM_HINT = "auto";
            NIXOS_OZONE_WL = "1";
          }
      );

      monitor = {
        output = "Unknown-1";
        disabled = true;
      };
    };
  };
}

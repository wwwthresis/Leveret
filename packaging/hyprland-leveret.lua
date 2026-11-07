-- Optional: Caelestia already enables blur globally.
-- This rule only adds a smooth pop-in animation. Put it in ~/.config/caelestia/hypr-user.lua
-- (if you use the old .conf format, ask for the windowrule variant).
hl.window_rule({ match = { class = "leveret" }, animation = "popin 80%" })

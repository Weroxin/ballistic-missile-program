local function double(name, setting_type, default, min, max, order)
  return {type = "double-setting", name = name, setting_type = setting_type, default_value = default,
    minimum_value = min, maximum_value = max, order = order}
end
local function bool(name, setting_type, default, order)
  return {type = "bool-setting", name = name, setting_type = setting_type, default_value = default, order = order}
end
data:extend({
  -- Startup: what the prototypes are built from (a restart applies them).
  bool("bmp-rocket-artillery", "startup", true, "a-a"),
  bool("bmp-air-defense", "startup", true, "a-b"),
  double("bmp-range-multiplier", "startup", 1, 0.25, 5, "b-a"),
  double("bmp-scatter-multiplier", "startup", 1, 0, 5, "b-b"),
  double("bmp-flight-time-multiplier", "startup", 1, 0.25, 5, "b-c"),
  double("bmp-prep-time-multiplier", "startup", 1, 0.1, 5, "b-d"),
  double("bmp-blast-damage-multiplier", "startup", 1, 0.1, 5, "c-a"),
  double("bmp-blast-radius-multiplier", "startup", 1, 0.25, 4, "c-b"),
  double("bmp-ad-range-multiplier", "startup", 1, 0.25, 4, "d-a"),
  double("bmp-ad-cooldown-multiplier", "startup", 1, 0.1, 5, "d-b"),
  double("bmp-explosion-size", "startup", 1, 0.25, 3, "e-a"),
  double("bmp-smoke-size", "startup", 1, 0.25, 3, "e-b"),
  double("bmp-trail-seconds", "startup", 15, 2, 60, "e-c"),
  bool("bmp-blast-flash", "startup", true, "e-d"),
  -- Map: read as things happen, so they can change mid-game.
  bool("bmp-launch-alerts", "runtime-global", true, "a"),
  {type = "string-setting", name = "bmp-fix-accuracy", setting_type = "runtime-global", default_value = "triangulated",
    allowed_values = {"triangulated", "exact"}, order = "a-a"},
  bool("bmp-circuit-fixes", "runtime-global", true, "a-b"),
  double("bmp-bunker-frequency", "runtime-global", 1, 0, 5, "b"),
  double("bmp-silo-frequency", "runtime-global", 2, 0, 5, "c"),
  double("bmp-failure-multiplier", "runtime-global", 1, 0, 3, "d-a"),
  bool("bmp-propulsion-failures", "runtime-global", true, "d-b"),
  bool("bmp-airframe-failures", "runtime-global", true, "d-c"),
  bool("bmp-guidance-failures", "runtime-global", true, "d-d"),
  bool("bmp-warhead-failures", "runtime-global", true, "d-e"),
  bool("bmp-pad-explosions", "runtime-global", true, "d-f"),
  bool("bmp-fueling-leaks", "runtime-global", true, "d-g"),
  bool("bmp-corrosion", "runtime-global", true, "d-h"),
  bool("bmp-cook-off", "runtime-global", true, "d-i"),
  double("bmp-intercept-multiplier", "runtime-global", 1, 0, 5, "e-a"),
  {type = "int-setting", name = "bmp-max-engagers", setting_type = "runtime-global", default_value = 2,
    minimum_value = 1, maximum_value = 10, order = "e-b"},
})

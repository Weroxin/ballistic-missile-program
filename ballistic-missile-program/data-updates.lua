for _, lab in pairs(data.raw.lab) do
  if lab.inputs then
    for _, s in pairs({"propulsion", "airframe", "guidance", "warhead"}) do
      table.insert(lab.inputs, "bmp-" .. s .. "-data")
    end
  end
end

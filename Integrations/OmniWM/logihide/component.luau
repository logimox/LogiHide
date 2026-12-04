--!strict
type Item = { id: string, name: string, image: string, w: number }
type Snapshot = { connected: boolean, items: {Item}, ringWidth: number?, ringHeight: number? }

return {
    views = {
        bar = function(ctx: Context): Element
            local provider = assert(ctx.instance).provider
            local state = provider.state.snapshot :: Snapshot?
            if not state or not state.connected then
                return ui.text({
                    text = "LogiHide",
                    help = "LogiHide · " .. tostring(provider.status),
                    onClick = function(_ctx: Context, _event: Event): () omniwm.provider.send("settings", {}) end,
                } :: TextProps)
            end
            local ring = ctx.data.appearance == "dark" and "ring-dark.png" or "ring-light.png"
            local row: Props = { gap = 3 }
            for _, item in ipairs(state.items or {}) do
                local id = item.id
                row[#row + 1] = ui.stack {
                    key = id, w = math.ceil(item.w or 20) + 6, h = 24, help = item.name,
                    onClick = function(_ctx: Context, _event: Event): () omniwm.provider.send("activate", { item = id, button = "left" }) end,
                    onRightClick = function(_ctx: Context, _event: Event): () omniwm.provider.send("activate", { item = id, button = "right" }) end,
                    if item.image and item.image ~= "" then
                        ui.image({ image = item.image, w = item.w or 20, h = 20 } :: ImageProps)
                    else ui.symbol({ name = "app.dashed", w = 16, h = 16 } :: SymbolProps),
                }
            end
            row[#row + 1] = ui.stack {
                key = "ring", w = (state.ringWidth or 30) + 6, h = 24,
                help = "LogiHide · DuoBar",
                onClick = function(_ctx: Context, event: Event): ()
                    omniwm.provider.send(event.shift and "toggle" or "ring", {})
                end,
                onRightClick = function(_ctx: Context, _event: Event): () omniwm.provider.send("settings", {}) end,
                ui.image({ image = "assets/" .. ring, w = state.ringWidth or 30, h = state.ringHeight or 22 } :: ImageProps),
            }
            return ui.row(row)
        end,
    },
}

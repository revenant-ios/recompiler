import("core.project.config")
import("core.project.project")

function main(output)
    config.load()
    for _, pkg in pairs(project.required_packages() or {}) do
        if pkg:name() == "swift-runtime" then
            io.writefile(output, pkg:installdir())
        end
    end
end

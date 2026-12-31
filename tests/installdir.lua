import("core.project.config")
import("core.project.project")

function main(name, output)
    config.load()
    for _, pkg in pairs(project.required_packages() or {}) do
        if pkg:name() == name then
            io.writefile(output, pkg:installdir())
        end
    end
end

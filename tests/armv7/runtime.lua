import("core.project.config")
import("core.project.project")

function main()
    config.load()
    for _, pkg in pairs(project.required_packages() or {}) do
        if pkg:name() == "swift-runtime" then
            print(pkg:installdir())
        end
    end
end

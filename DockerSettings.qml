import QtQuick
import qs.Common
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginSettings {
    id: root
    pluginId: DockerService.pluginId

    component SectionTitle: Column {
        id: section

        property string text: ""

        width: parent.width
        spacing: Theme.spacingM

        StyledRect {
            width: parent.width
            height: Theme.dividerWidth
            radius: 0
            color: Theme.outlineVariant
        }

        StyledText {
            width: parent.width
            text: section.text
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            color: Theme.primary
            elide: Text.ElideRight
        }
    }

    StringSetting {
        settingKey: "dockerBinary"
        label: "Container Runtime Binary"
        description: "Path or name of container runtime binaries to use, comma-separated (e.g., 'docker', 'podman', or 'docker,podman')."
        defaultValue: DockerService.defaults.dockerBinary
        placeholder: DockerService.defaults.dockerBinary
    }

    StringSetting {
        settingKey: "terminalApp"
        label: "Terminal Application"
        description: "Command used to launch terminal windows for exec and logs."
        defaultValue: DockerService.defaults.terminalApp
        placeholder: DockerService.defaults.terminalApp
    }

    StringSetting {
        settingKey: "shellPath"
        label: "Shell Path"
        description: "Shell to use when executing commands in containers (note: many containers will only have /bin/sh installed.)"
        defaultValue: DockerService.defaults.shellPath
        placeholder: DockerService.defaults.shellPath
    }

    SectionTitle {
        text: "Refresh"
    }

    SliderSetting {
        settingKey: "debounceDelay"
        label: "Debounce Delay"
        description: "Delay before refreshing container list after Docker events (prevents excessive updates during rapid changes)."
        defaultValue: DockerService.defaults.debounceDelay
        minimum: 100
        maximum: 2000
        unit: "ms"
        leftIcon: "schedule"
    }

    SliderSetting {
        settingKey: "pollingInterval"
        label: "Background Polling Interval"
        description: "Fallback polling interval to refresh container state. Useful when event-based updates don't work reliably in the background. Set to 0 to disable polling."
        defaultValue: DockerService.defaults.pollingInterval
        minimum: 0
        maximum: 120000
        unit: "ms"
        leftIcon: "sync"
    }

    SectionTitle {
        text: "Display"
    }

    ToggleSetting {
        settingKey: "showPorts"
        label: "Show Port Mappings"
        description: "Display container port mappings when expanding containers in the widget."
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "autoScrollOnExpand"
        label: "Auto-scroll on Expand"
        description: "Scroll an expanded container or project into view."
        defaultValue: true
    }
}

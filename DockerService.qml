pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

Item {
    id: root

    readonly property var defaults: ({
        debounceDelay: 300,
        dockerBinary: "docker",
        terminalApp: "alacritty --hold",
        shellPath: "/bin/sh",
        pollingInterval: 0
    })

    readonly property string pluginId: "dockerManager"

    property bool systemdRunAvailable: false
    property bool dockerAvailable: false
    property int debounceDelay: defaults.debounceDelay
    property string dockerBinary: defaults.dockerBinary
    property var runtimeBinaries: []
    property var availableBinaries: ({})
    property var containersByRuntime: ({})
    property var containerRuntimeMap: ({})
    property var projectRuntimeMap: ({})
    property string terminalApp: defaults.terminalApp
    property string shellPath: defaults.shellPath
    property int pollingInterval: defaults.pollingInterval

    function parseBinaries(value) {
        const seen = {};
        const list = [];
        String(value || defaults.dockerBinary).split(",").forEach(part => {
            const bin = part.trim();
            if (bin && !seen[bin]) {
                seen[bin] = true;
                list.push(bin);
            }
        });
        return list.length > 0 ? list : [defaults.dockerBinary];
    }

    function getBinaryForContainer(containerId) {
        return containerRuntimeMap[containerId] || runtimeBinaries[0] || defaults.dockerBinary;
    }

    function getBinaryForProject(workingDir) {
        return projectRuntimeMap[workingDir] || runtimeBinaries[0] || defaults.dockerBinary;
    }

    function loadSettings() {
        const load = key => PluginService.loadPluginData(pluginId, key) || defaults[key];
        debounceDelay = load("debounceDelay");
        dockerBinary = load("dockerBinary");
        const newBinaries = parseBinaries(dockerBinary);
        if (JSON.stringify(newBinaries) !== JSON.stringify(runtimeBinaries)) {
            availableBinaries = ({});
            containersByRuntime = ({});
            runtimeBinaries = newBinaries;
        }
        terminalApp = load("terminalApp");
        shellPath = load("shellPath");
        pollingInterval = load("pollingInterval");

        refresh();
    }

    Component.onCompleted: {
        loadSettings();
        initialize();
    }

    Connections {
        target: PluginService
        function onPluginDataChanged(pluginId) {
            if (pluginId === root.pluginId) {
                loadSettings();
            }
        }
    }

    function getDockerEventCommand(binary) {
        return [binary || runtimeBinaries[0] || defaults.dockerBinary, "events", "--format", "json", "--filter", "type=container"];
    }

    property var debounceTimer: Timer {
        interval: root.debounceDelay
        running: false
        repeat: false
        onTriggered: fetchContainers()
    }

    Instantiator {
        id: eventsInstantiator
        model: root.runtimeBinaries

        delegate: Item {
            required property string modelData
            readonly property string binary: modelData

            property var eventsProcess: Process {
                command: root.getDockerEventCommand(binary)
                running: true

                stdout: SplitParser {
                    onRead: data => {
                        try {
                            const event = JSON.parse(data);
                            const action = event.Status || event.status;

                            if (["start", "stop", "die", "died", "kill", "restart", "pause", "unpause", "create", "destroy", "remove", "cleanup"].includes(action)) {
                                console.log(`DockerManager (${binary}): Container event detected - ${action}`);
                                root.debounceTimer.restart();
                            }
                        } catch (e) {
                            console.error(`DockerManager (${binary}): Failed to parse container event:`, e, data);
                        }
                    }
                }

                onRunningChanged: {
                    if (!running) {
                        console.log(`DockerManager (${binary}): Container events process not running`);
                        restartTimer.start();
                    }
                }
            }

            property var restartTimer: Timer {
                interval: 5000
                running: false
                repeat: false
                onTriggered: {
                    if (root.availableBinaries[binary]) {
                        console.log(`DockerManager (${binary}): Attempting to restart events listener...`);
                        eventsProcess.running = true;
                    } else {
                        root.refresh();
                        eventsProcess.running = true;
                    }
                }
            }
        }
    }

    property var availabilityRetryTimer: Timer {
        interval: 5000
        running: false
        repeat: false
        onTriggered: refresh()
    }

    property var pollingTimer: Timer {
        interval: root.pollingInterval
        running: root.dockerAvailable && root.pollingInterval > 0
        repeat: true
        onTriggered: {
            console.log("DockerManager: Polling for container state updates");
            fetchContainers();
        }
    }

    function initialize() {
        Proc.runCommand(`${pluginId}.systemdRunCheck`, ["which", "systemd-run"], (stdout, exitCode) => {
            systemdRunAvailable = exitCode === 0;
        }, 100);

        refresh();
    }

    function refresh() {
        runtimeBinaries.forEach(bin => {
            Proc.runCommand(`${pluginId}.dockerCheck.${bin}`, [bin, "info"], (stdout, exitCode) => {
                if (!runtimeBinaries.includes(bin))
                    return;
                const isAvail = exitCode === 0;
                availableBinaries[bin] = isAvail;
                const anyAvailable = runtimeBinaries.some(b => availableBinaries[b]);
                root.dockerAvailable = anyAvailable;
                PluginService.setGlobalVar("dockerManager", "dockerAvailable", root.dockerAvailable);
                if (isAvail) {
                    fetchContainersForBinary(bin);
                } else {
                    containersByRuntime[bin] = [];
                    rebuildAndPublishContainers();
                    if (!anyAvailable) {
                        availabilityRetryTimer.start();
                    }
                }
            }, 100);
        });
    }

    function fetchContainers() {
        runtimeBinaries.forEach(bin => {
            if (availableBinaries[bin]) {
                fetchContainersForBinary(bin);
            }
        });
    }

    function fetchContainersForBinary(bin) {
        const cmd = sh`ids=$(${bin} container ls -aq); if [ -n "$ids" ]; then ${bin} container inspect $ids; else echo '[]'; fi`;
        Proc.runCommand(`${pluginId}.dockerInspect.${bin}`, ["sh", "-c", cmd], (stdout, exitCode) => {
            if (!runtimeBinaries.includes(bin))
                return;
            if (exitCode === 0) {
                try {
                    const parsed = JSON.parse(stdout).map(container => {
                        try {
                            const labels = container.Config?.Labels || {};
                            const state = container.State?.Status || "";
                            const startedAt = new Date(container.State?.StartedAt || 0).getTime();
                            const finishedAt = new Date(container.State?.FinishedAt || 0).getTime();
                            const lastActivity = Math.max(startedAt, finishedAt);

                            const ports = [];
                            const portBindings = container.NetworkSettings?.Ports || {};
                            for (const [containerPort, hostBindings] of Object.entries(portBindings)) {
                                if (hostBindings && hostBindings.length > 0) {
                                    hostBindings.forEach(binding => {
                                        const hostPort = binding.HostPort;
                                        const hostIp = binding.HostIp || "0.0.0.0";
                                        if (hostPort) {
                                            ports.push({
                                                containerPort: containerPort,
                                                hostPort: hostPort,
                                                hostIp: hostIp
                                            });
                                        }
                                    });
                                }
                            }

                            return {
                                id: container.Id || "",
                                runtime: bin,
                                name: container.Name?.replace(/^\//, "") || "",
                                status: `${state.charAt(0).toUpperCase() + state.slice(1)}`,
                                state: state,
                                image: container.Config?.Image || container.ImageName || "",
                                isRunning: container.State?.Running || false,
                                isPaused: container.State?.Paused || false,
                                created: container.Created || "",
                                lastActivity: lastActivity,
                                ports: ports,
                                composeProject: labels["com.docker.compose.project"] || labels["io.podman.compose.project"] || "",
                                composeService: labels["com.docker.compose.service"] || labels["io.podman.compose.service"] || "",
                                composeWorkingDir: labels["com.docker.compose.project.working_dir"] || "",
                                composeConfigFiles: labels["com.docker.compose.project.config_files"] || ""
                            };
                        } catch (e) {
                            console.error(`DockerManager (${bin}): Failed to parse container data:`, e, container);
                            return null;
                        }
                    }).filter(c => c !== null);

                    containersByRuntime[bin] = parsed;
                    rebuildAndPublishContainers();
                } catch (e) {
                    console.error(`DockerManager (${bin}): Failed to parse inspect output:`, e);
                    containersByRuntime[bin] = [];
                    rebuildAndPublishContainers();
                }
            } else {
                containersByRuntime[bin] = [];
                rebuildAndPublishContainers();
            }
        }, 100);
    }

    function rebuildAndPublishContainers() {
        const merged = [];
        runtimeBinaries.forEach(bin => {
            const list = containersByRuntime[bin];
            if (Array.isArray(list)) {
                list.forEach(c => merged.push(c));
            }
        });

        const containers = merged.sort((a, b) => {
            const priority = {
                running: 1,
                paused: 2,
                default: 3
            };
            const aPriority = priority[a.state] || priority.default;
            const bPriority = priority[b.state] || priority.default;
            if (aPriority !== bPriority)
                return aPriority - bPriority;
            if (a.lastActivity !== b.lastActivity)
                return b.lastActivity - a.lastActivity;
            return a.name.localeCompare(b.name);
        });

        const newContainerRuntimeMap = {};
        const newProjectRuntimeMap = {};
        const projectMap = {};
        containers.forEach(container => {
            newContainerRuntimeMap[container.id] = container.runtime;
            if (container.composeWorkingDir) {
                newProjectRuntimeMap[container.composeWorkingDir] = container.runtime;
            }
            if (container.composeProject) {
                if (!projectMap[container.composeProject]) {
                    projectMap[container.composeProject] = {
                        name: container.composeProject,
                        containers: [],
                        runningCount: 0,
                        totalCount: 0,
                        workingDir: container.composeWorkingDir,
                        configFile: container.composeConfigFiles
                    };
                } else {
                    if (!projectMap[container.composeProject].workingDir && container.composeWorkingDir) {
                        projectMap[container.composeProject].workingDir = container.composeWorkingDir;
                    }
                    if (!projectMap[container.composeProject].configFile && container.composeConfigFiles) {
                        projectMap[container.composeProject].configFile = container.composeConfigFiles;
                    }
                }
                projectMap[container.composeProject].containers.push(container);
                projectMap[container.composeProject].totalCount++;
                if (container.isRunning) {
                    projectMap[container.composeProject].runningCount++;
                }
            }
        });

        Object.values(projectMap).forEach(project => {
            if (!project.configFile) {
                project.configFile = "compose.yaml";
            }
        });

        containerRuntimeMap = newContainerRuntimeMap;
        projectRuntimeMap = newProjectRuntimeMap;

        updateContainers(containers, containers.filter(c => c.isRunning).length, Object.values(projectMap).sort((a, b) => {
            if (a.runningCount !== b.runningCount)
                return b.runningCount - a.runningCount;
            return a.name.localeCompare(b.name);
        }));
    }

    function updateContainers(containers = [], runningContainers = 0, composeProjects = []) {
        PluginService.setGlobalVar(pluginId, "containers", containers);
        PluginService.setGlobalVar(pluginId, "runningContainers", runningContainers);
        PluginService.setGlobalVar(pluginId, "composeProjects", composeProjects);
    }

    function executeAction(containerId, action) {
        const bin = getBinaryForContainer(containerId);
        const commands = {
            start: [bin, "start", containerId],
            stop: [bin, "stop", containerId],
            restart: [bin, "restart", containerId],
            pause: [bin, "pause", containerId],
            unpause: [bin, "unpause", containerId]
        };

        if (commands[action]) {
            const cmdArray = systemdRunAvailable ? ["systemd-run", "--user", "--scope", "--", ...commands[action]] : commands[action];
            Quickshell.execDetached(cmdArray);
            Qt.callLater(() => {
                root.refresh();
            });
            return true;
        }
        return false;
    }

    function executeComposeAction(workingDir, configFiles, action) {
        if (!workingDir) {
            console.error("DockerManager: Cannot execute compose action without working directory");
            return false;
        }
        const bin = getBinaryForProject(workingDir);
        const configFlags = [];
        for (const configFile of configFiles.split(',')) {
            configFlags.push("-f", configFile.trim());
        }

        const composeCommands = {
            up: ["up", "-d"],
            down: ["down"],
            restart: ["restart"],
            stop: ["stop"],
            start: ["start"],
            pull: ["pull"],
        };

        if (action === "logs") {
            const cmd = sh`cd ${workingDir} && ${bin} compose ${configFlags} logs -f`;
            Quickshell.execDetached(["sh", "-c", sh`${raw(terminalApp)} -e sh -c ${cmd}`]);
            return true;
        }

        if (composeCommands[action]) {
            const cmd = ["sh", "-c", sh`cd ${workingDir} && ${bin} compose ${configFlags} ${composeCommands[action]}`];
            const cmdArray = systemdRunAvailable ? ["systemd-run", "--user", "--scope", "--", ...cmd] : cmd;
            Quickshell.execDetached(cmdArray);
            Qt.callLater(() => {
                root.refresh();
            });
            return true;
        }
        return false;
    }

    function openLogs(containerId) {
        const bin = getBinaryForContainer(containerId);
        Quickshell.execDetached(["sh", "-c", sh`${raw(terminalApp)} -e ${bin} logs -f ${containerId}`]);
    }

    function openExec(containerId) {
        const bin = getBinaryForContainer(containerId);
        Quickshell.execDetached(["sh", "-c", sh`${raw(terminalApp)} -e ${bin} exec -it ${containerId} ${shellPath}`]);
    }

    function sh(literals, ...values) {
        return values.reduce((prev, value, i) => prev + escapeShell(value) + literals[i + 1], literals[0]);
    }

    function raw(arg) {
        return { shRaw: arg }
    }

    function escapeShell(arg) {
        if (arg == null) {
            return "";
        }
        
        if (Array.isArray(arg)) {
            return arg.map(x => escapeShell(x)).join(" ");
        }
        
        if (arg?.shRaw) {
            return arg.shRaw;
        }

        const str = String(arg);
        
        if (/^[\w-+=/.,]+$/.test(str)) {
            return str;
        }
        
        return `'${str.replace(/'/g, `'"'"'`)}'`;
    }
}

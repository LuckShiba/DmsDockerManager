pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginComponent {
    id: root

    readonly property string servicePluginId: DockerService.pluginId
    property var expandedContainers: ({})
    property var expandedProjects: ({})
    property bool groupByCompose: pluginData.groupByCompose || false
    property bool showPorts: pluginData.showPorts ?? true
    property bool autoScrollOnExpand: pluginData.autoScrollOnExpand ?? true
    property string selectedItemId: ""
    property bool selectedIsContainer: false
    property string selectedParentProject: ""
    property int selectedActionIndex: -1
    property bool keyboardNavigationActive: false
    property var containerListView: null
    property var projectListView: null

    readonly property real maxListHeight: Theme.listItemHeight * 7 + Theme.groupedListGap * 6

    onExpandedProjectsChanged: {
        if (keyboardNavigationActive && groupByCompose)
            ensureValidSelection();
    }

    PluginGlobalVar {
        id: globalDockerAvailable
        varName: "dockerAvailable"
        defaultValue: false
    }

    PluginGlobalVar {
        id: globalContainers
        varName: "containers"
        defaultValue: []
    }

    PluginGlobalVar {
        id: globalRunningContainers
        varName: "runningContainers"
        defaultValue: 0
    }

    PluginGlobalVar {
        id: globalComposeProjects
        varName: "composeProjects"
        defaultValue: []
        onValueChanged: {
            if (globalComposeProjects.value.length > 0 || !root.groupByCompose)
                return;
            root.setGroupByCompose(false);
        }
    }

    function setGroupByCompose(grouped) {
        groupByCompose = grouped;
        pluginService?.savePluginData(servicePluginId, "groupByCompose", grouped);
    }

    function containerActions(container) {
        const id = container.id || container.name;
        return [
            {
                icon: container.isRunning ? "refresh" : "play_arrow",
                label: container.isRunning ? "Restart" : "Start",
                enabled: !container.isPaused,
                run: () => executeAction(id, container.isRunning ? "restart" : "start")
            },
            {
                icon: container.isPaused ? "resume" : "pause",
                label: container.isPaused ? "Unpause" : "Pause",
                enabled: container.isRunning || container.isPaused,
                run: () => executeAction(id, container.isPaused ? "unpause" : "pause")
            },
            {
                icon: "stop",
                label: "Stop",
                enabled: container.isRunning || container.isPaused,
                run: () => executeAction(id, "stop")
            },
            {
                icon: "terminal",
                label: "Shell",
                enabled: container.isRunning,
                run: () => DockerService.openExec(id)
            },
            {
                icon: "description",
                label: "Logs",
                enabled: true,
                run: () => DockerService.openLogs(id)
            }
        ];
    }

    function projectActions(project) {
        const compose = action => executeComposeAction(project.workingDir, project.configFile, action);
        return [
            {
                icon: "play_arrow",
                label: "Start All",
                enabled: project.runningCount < project.totalCount,
                run: () => compose("start")
            },
            {
                icon: "refresh",
                label: "Restart All",
                enabled: project.runningCount > 0,
                run: () => compose("restart")
            },
            {
                icon: "stop",
                label: "Stop All",
                enabled: project.runningCount > 0,
                run: () => compose("stop")
            },
            {
                icon: "description",
                label: "View Logs",
                enabled: true,
                run: () => compose("logs")
            }
        ];
    }

    function toggleContainer(containerId, parentProject) {
        const expanded = expandedContainers;
        const wasExpanded = expanded[containerId] || false;
        expanded[containerId] = !wasExpanded;
        expandedContainers = expanded;
        expandedContainersChanged();
        if (wasExpanded || keyboardNavigationActive || !autoScrollOnExpand)
            return;
        selectedItemId = containerId;
        selectedIsContainer = true;
        selectedParentProject = parentProject || "";
        ensureVisible();
    }

    function toggleProject(projectName) {
        const expanded = expandedProjects;
        const wasExpanded = expanded[projectName] || false;
        expanded[projectName] = !wasExpanded;
        expandedProjects = expanded;
        expandedProjectsChanged();
        if (wasExpanded || keyboardNavigationActive || !autoScrollOnExpand)
            return;
        selectedItemId = projectName;
        selectedIsContainer = false;
        selectedParentProject = "";
        ensureVisible();
    }

    function executeAction(containerId, action) {
        if (DockerService.executeAction(containerId, action))
            ToastService.showInfo("Executing " + action + " on container");
    }

    function executeComposeAction(workingDir, configFile, action) {
        if (DockerService.executeComposeAction(workingDir, configFile, action))
            ToastService.showInfo("Executing " + action + " on project");
    }

    function buildNavigableList() {
        if (!groupByCompose)
            return globalContainers.value.map(c => ({
                        type: "container",
                        id: c.id,
                        data: c
                    }));

        const list = [];
        globalComposeProjects.value.forEach(project => {
            list.push({
                type: "project",
                id: project.name,
                data: project
            });
            if (!expandedProjects[project.name])
                return;
            project.containers.forEach(container => {
                list.push({
                    type: "container",
                    id: container.name,
                    data: container,
                    parentProject: project.name
                });
            });
        });
        return list;
    }

    function findItemIndexById(itemId) {
        return buildNavigableList().findIndex(item => item.id === itemId);
    }

    function getSelectedIndex() {
        return selectedItemId ? findItemIndexById(selectedItemId) : -1;
    }

    function selectItem(item) {
        selectedItemId = item.id;
        selectedIsContainer = item.type === "container";
        selectedParentProject = item.parentProject || "";
    }

    function ensureValidSelection() {
        const list = buildNavigableList();
        if (!list.length) {
            selectedItemId = "";
            selectedIsContainer = false;
            selectedParentProject = "";
            return;
        }
        if (selectedItemId && findItemIndexById(selectedItemId) !== -1)
            return;
        selectItem(list[0]);
    }

    function selectedActions() {
        const item = buildNavigableList()[getSelectedIndex()];
        if (!item)
            return [];
        return selectedIsContainer ? containerActions(item.data) : projectActions(item.data);
    }

    function findNextEnabledAction(fromIndex) {
        const actions = selectedActions();
        for (let i = fromIndex + 1; i < actions.length; i++) {
            if (actions[i].enabled)
                return i;
        }
        return -1;
    }

    function findPreviousEnabledAction(fromIndex) {
        const actions = selectedActions();
        for (let i = fromIndex - 1; i >= 0; i--) {
            if (actions[i].enabled)
                return i;
        }
        return -1;
    }

    function startKeyboardNavigation() {
        if (keyboardNavigationActive)
            return false;
        keyboardNavigationActive = true;
        ensureValidSelection();
        return true;
    }

    function selectNext() {
        const list = buildNavigableList();
        if (!list.length || startKeyboardNavigation())
            return;

        if (selectedActionIndex >= 0) {
            const nextAction = findNextEnabledAction(selectedActionIndex);
            if (nextAction >= 0) {
                selectedActionIndex = nextAction;
                return;
            }
            selectedActionIndex = -1;
        }

        const currentIndex = getSelectedIndex();
        if (currentIndex >= list.length - 1)
            return;
        selectItem(list[currentIndex + 1]);
        ensureVisible();
    }

    function selectPrevious() {
        const list = buildNavigableList();
        if (!list.length || startKeyboardNavigation())
            return;

        if (selectedActionIndex >= 0) {
            const prevAction = findPreviousEnabledAction(selectedActionIndex);
            if (prevAction >= 0) {
                selectedActionIndex = prevAction;
                return;
            }
            selectedActionIndex = -1;
            ensureVisible();
            return;
        }

        const currentIndex = getSelectedIndex();
        if (currentIndex <= 0)
            return;
        selectItem(list[currentIndex - 1]);
        ensureVisible();
    }

    function getExpandedState(itemId) {
        return selectedIsContainer ? (expandedContainers[itemId] || false) : (expandedProjects[itemId] || false);
    }

    function toggleItem() {
        if (selectedIsContainer) {
            toggleContainer(selectedItemId, selectedParentProject);
            return;
        }
        toggleProject(selectedItemId);
    }

    function toggleSelected() {
        if (!selectedItemId)
            return;

        if (selectedActionIndex >= 0) {
            const action = selectedActions()[selectedActionIndex];
            if (action?.enabled)
                action.run();
            return;
        }

        toggleItem();
        ensureVisible();
    }

    function ensureVisible() {
        if (!selectedItemId)
            return;
        const listView = groupByCompose ? projectListView : containerListView;
        if (!listView)
            return;

        Qt.callLater(() => {
            const index = groupByCompose ? getSelectedProjectIndex() : getSelectedIndex();
            if (index < 0)
                return;
            const keepNestedBodyVisible = groupByCompose && selectedIsContainer && getExpandedState(selectedItemId);
            listView.positionViewAtIndex(index, keepNestedBodyVisible ? ListView.End : ListView.Contain);
        });
    }

    function enterActions() {
        if (!selectedItemId || selectedActionIndex >= 0)
            return;
        if (!getExpandedState(selectedItemId))
            toggleSelected();
        selectedActionIndex = Math.max(0, findNextEnabledAction(-1));
        ensureVisible();
    }

    function exitActions() {
        if (selectedActionIndex >= 0) {
            selectedActionIndex = -1;
            ensureVisible();
            return;
        }

        if (getExpandedState(selectedItemId)) {
            toggleItem();
            return;
        }

        if (!groupByCompose || !selectedIsContainer || !selectedParentProject)
            return;
        selectedItemId = selectedParentProject;
        selectedIsContainer = false;
        selectedParentProject = "";
        ensureVisible();
    }

    function toggleViewMode() {
        setGroupByCompose(!groupByCompose);
        selectedItemId = "";
        selectedIsContainer = false;
        selectedParentProject = "";
        selectedActionIndex = -1;
        ensureValidSelection();
    }

    function getSelectedProjectIndex() {
        if (!groupByCompose || !selectedItemId)
            return -1;
        const projectName = selectedIsContainer ? selectedParentProject : selectedItemId;
        return globalComposeProjects.value.findIndex(p => p.name === projectName);
    }

    component DockerIcon: DNFIcon {
        name: "docker"
        size: root.iconSize
        color: {
            if (!globalDockerAvailable.value)
                return Theme.error;
            if (globalRunningContainers.value > 0)
                return Theme.primary;
            return Theme.widgetIconColor;
        }
    }

    component DockerCount: StyledText {
        text: globalRunningContainers.value.toString()
        font.pixelSize: root.textSize
        color: Theme.widgetTextColor
        visible: globalRunningContainers.value > 0
    }

    component MessageCard: DCard {
        id: messageCard

        property string iconName: ""
        property string heading: ""
        property string hint: ""

        restRadius: Theme.cornerRadiusL
        height: messageLayout.implicitHeight + pad * 2

        Column {
            id: messageLayout
            width: parent.width
            spacing: Theme.spacingS

            DIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: messageCard.iconName
                size: Theme.iconSizeLarge
                color: Theme.onSurfaceVariant
            }

            StyledText {
                width: parent.width
                text: messageCard.heading
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightMedium
                color: Theme.onSurface
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }

            StyledText {
                width: parent.width
                visible: text !== ""
                text: messageCard.hint
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }
        }
    }

    component EntryHeader: DListItem {
        id: entryHeader

        property string iconName: ""
        property color iconColor: contentColor
        property string title: ""
        property string subtitle: ""
        property bool expanded: false

        width: parent.width
        Accessible.name: title

        DIcon {
            id: leadingIcon
            anchors.left: parent.left
            anchors.leftMargin: Theme.spacingM
            anchors.verticalCenter: parent.verticalCenter
            name: entryHeader.iconName
            size: Theme.iconSize
            color: entryHeader.isSelected ? entryHeader.contentColor : entryHeader.iconColor
        }

        Column {
            anchors.left: leadingIcon.right
            anchors.leftMargin: Theme.spacingM
            anchors.right: chevron.left
            anchors.rightMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter

            StyledText {
                width: parent.width
                text: entryHeader.title
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightMedium
                color: entryHeader.contentColor
                elide: Text.ElideRight
            }

            StyledText {
                width: parent.width
                visible: text !== ""
                text: entryHeader.subtitle
                font.pixelSize: Theme.fontSizeSmall
                color: entryHeader.supportingContentColor
                elide: Text.ElideRight
            }
        }

        DIcon {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.spacingM
            anchors.verticalCenter: parent.verticalCenter
            name: entryHeader.expanded ? "expand_less" : "expand_more"
            size: Theme.iconSize
            color: entryHeader.supportingContentColor
        }
    }

    component EntryBody: DCard {
        property bool lastInGroup: true

        restRadius: Theme.groupedListInnerRadius
        bottomLeftRadius: lastInGroup ? Theme.groupedListOuterRadius : Theme.groupedListInnerRadius
        bottomRightRadius: bottomLeftRadius
    }

    component ActionRow: Row {
        id: actionRow

        property var actions: []
        property bool keyboardTarget: false

        width: parent.width
        spacing: Theme.spacingXS

        Repeater {
            model: actionRow.actions

            DIconButton {
                required property var modelData
                required property int index

                width: (actionRow.width - actionRow.spacing * (actionRow.actions.length - 1)) / actionRow.actions.length
                variant: actionRow.keyboardTarget && root.selectedActionIndex === index ? "filled" : "tonal"
                iconName: modelData.icon
                tooltipText: modelData.label
                Accessible.name: modelData.label
                enabled: modelData.enabled
                onClicked: {
                    root.keyboardNavigationActive = false;
                    modelData.run();
                }
            }
        }
    }

    component ContainerEntry: Column {
        id: containerEntry

        property var containerData: null
        property string parentProject: ""
        property bool nested: false
        property bool firstInGroup: true
        property bool lastInGroup: true
        readonly property string entryId: nested ? (containerData?.name ?? "") : (containerData?.id ?? "")
        readonly property bool isExpanded: root.expandedContainers[entryId] || false
        readonly property bool isCurrentItem: root.keyboardNavigationActive && root.groupByCompose === nested && root.selectedIsContainer && root.selectedItemId === entryId
        readonly property bool hasPorts: root.showPorts && (containerData?.ports?.length ?? 0) > 0
        readonly property color surfaceColor: Theme.foregroundColor(nested ? Theme.chipSurface : Theme.cardSurface)

        width: parent.width
        spacing: Theme.groupedListGap

        EntryHeader {
            iconName: "deployed_code"
            iconColor: {
                if (containerEntry.containerData?.isPaused)
                    return Theme.warning;
                if (containerEntry.containerData?.isRunning)
                    return Theme.primary;
                return supportingContentColor;
            }
            title: (containerEntry.nested && containerEntry.containerData?.composeService) || containerEntry.containerData?.name || ""
            subtitle: containerEntry.containerData?.image ?? ""
            expanded: containerEntry.isExpanded
            surfaceColor: containerEntry.surfaceColor
            firstInGroup: containerEntry.firstInGroup
            lastInGroup: containerEntry.lastInGroup && !containerEntry.isExpanded
            isSelected: containerEntry.isCurrentItem
            onClicked: {
                root.keyboardNavigationActive = false;
                root.toggleContainer(containerEntry.entryId, containerEntry.parentProject);
            }
        }

        EntryBody {
            width: parent.width
            visible: containerEntry.isExpanded
            height: visible ? containerBody.implicitHeight + pad * 2 : 0
            color: containerEntry.surfaceColor
            lastInGroup: containerEntry.lastInGroup

            Column {
                id: containerBody
                width: parent.width
                spacing: Theme.spacingS

                Flow {
                    width: parent.width
                    spacing: Theme.spacingXS
                    visible: containerEntry.hasPorts

                    Repeater {
                        model: containerEntry.hasPorts ? containerEntry.containerData.ports : []

                        DDetailChip {
                            required property var modelData

                            value: modelData.hostPort + " → " + modelData.containerPort.replace(/\/(tcp|udp)$/, "")
                            color: containerEntry.nested ? Theme.chipSurfaceNested : Theme.chipSurface
                            border.width: 0
                        }
                    }
                }

                ActionRow {
                    actions: containerEntry.containerData ? root.containerActions(containerEntry.containerData) : []
                    keyboardTarget: containerEntry.isCurrentItem
                }
            }
        }
    }

    component ProjectEntry: Column {
        id: projectEntry

        property var projectData: null
        property bool firstInGroup: true
        property bool lastInGroup: true
        readonly property string projectName: projectData?.name ?? ""
        readonly property bool isExpanded: root.expandedProjects[projectName] || false
        readonly property bool isCurrentItem: root.keyboardNavigationActive && root.groupByCompose && !root.selectedIsContainer && root.selectedItemId === projectName

        width: parent.width
        spacing: Theme.groupedListGap

        EntryHeader {
            iconName: "account_tree"
            iconColor: {
                const running = projectEntry.projectData?.runningCount ?? 0;
                const total = projectEntry.projectData?.totalCount ?? 0;
                if (total > 0 && running === total)
                    return Theme.primary;
                if (running > 0)
                    return Theme.warning;
                return supportingContentColor;
            }
            title: projectEntry.projectName
            subtitle: `${projectEntry.projectData?.runningCount ?? 0}/${projectEntry.projectData?.totalCount ?? 0} running`
            expanded: projectEntry.isExpanded
            firstInGroup: projectEntry.firstInGroup
            lastInGroup: projectEntry.lastInGroup && !projectEntry.isExpanded
            isSelected: projectEntry.isCurrentItem
            onClicked: {
                root.keyboardNavigationActive = false;
                root.toggleProject(projectEntry.projectName);
            }
        }

        EntryBody {
            width: parent.width
            visible: projectEntry.isExpanded
            height: visible ? projectBody.implicitHeight + pad * 2 : 0
            lastInGroup: projectEntry.lastInGroup

            Column {
                id: projectBody
                width: parent.width
                spacing: Theme.spacingS

                ActionRow {
                    actions: projectEntry.projectData ? root.projectActions(projectEntry.projectData) : []
                    keyboardTarget: projectEntry.isCurrentItem
                }

                Column {
                    width: parent.width
                    spacing: Theme.groupedListGap

                    Repeater {
                        id: serviceRepeater

                        model: ScriptModel {
                            values: projectEntry.isExpanded ? (projectEntry.projectData?.containers ?? []) : []
                            objectProp: "name"
                        }

                        ContainerEntry {
                            required property var modelData
                            required property int index

                            containerData: modelData
                            parentProject: projectEntry.projectName
                            nested: true
                            firstInGroup: index === 0
                            lastInGroup: index === serviceRepeater.count - 1
                        }
                    }
                }
            }
        }
    }

    horizontalBarPill: Row {
        spacing: Theme.spacingXS

        DockerIcon {
            anchors.verticalCenter: parent.verticalCenter
        }

        DockerCount {
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    verticalBarPill: Column {
        spacing: Theme.spacingXS

        DockerIcon {
            anchors.horizontalCenter: parent.horizontalCenter
        }

        DockerCount {
            anchors.horizontalCenter: parent.horizontalCenter
        }
    }

    popoutContent: Component {
        FocusScope {
            id: popout

            property var parentPopout: null
            readonly property bool available: globalDockerAvailable.value
            readonly property bool hasContainers: globalContainers.value.length > 0
            readonly property real bodyHeight: parentPopout ? parentPopout.renderedAlignedHeight - PopoutMetrics.contentPadding * 2 : implicitHeight
            readonly property bool bodyGrowing: bodyHeight < implicitHeight - 1

            implicitHeight: popoutColumn.implicitHeight
            height: bodyGrowing ? Math.max(0, bodyHeight) : implicitHeight
            clip: bodyGrowing
            focus: true

            Connections {
                target: popout.parentPopout
                function onOpened() {
                    Qt.callLater(() => popout.forceActiveFocus());
                }
            }

            Keys.onPressed: event => {
                const ctrl = event.modifiers & Qt.ControlModifier;
                switch (event.key) {
                case Qt.Key_Down:
                case Qt.Key_Tab:
                    root.selectNext();
                    break;
                case Qt.Key_Up:
                case Qt.Key_Backtab:
                    root.selectPrevious();
                    break;
                case Qt.Key_J:
                case Qt.Key_N:
                    if (!ctrl)
                        return;
                    root.selectNext();
                    break;
                case Qt.Key_K:
                case Qt.Key_P:
                    if (!ctrl)
                        return;
                    root.selectPrevious();
                    break;
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Space:
                    root.toggleSelected();
                    break;
                case Qt.Key_Right:
                    root.enterActions();
                    break;
                case Qt.Key_L:
                    if (!ctrl)
                        return;
                    root.enterActions();
                    break;
                case Qt.Key_Left:
                    root.exitActions();
                    break;
                case Qt.Key_H:
                    if (!ctrl)
                        return;
                    root.exitActions();
                    break;
                case Qt.Key_V:
                    root.toggleViewMode();
                    break;
                default:
                    return;
                }
                event.accepted = true;
            }

            Column {
                id: popoutColumn
                width: parent.width
                spacing: PopoutMetrics.contentGap

                Item {
                    width: parent.width
                    height: Math.max(headerTitle.implicitHeight, viewToggle.height)
                    visible: popout.available && popout.hasContainers

                    StyledText {
                        id: headerTitle
                        anchors.left: parent.left
                        anchors.right: viewToggle.visible ? viewToggle.left : parent.right
                        anchors.rightMargin: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        text: globalRunningContainers.value === 1 ? "1 running container" : `${globalRunningContainers.value} running containers`
                        font.pixelSize: Theme.fontSizeLarge
                        font.weight: Theme.fontWeightMedium
                        color: Theme.onSurface
                        elide: Text.ElideRight
                    }

                    DButtonGroup {
                        id: viewToggle
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        visible: globalComposeProjects.value.length > 0
                        size: "small"
                        iconOnly: true
                        model: [
                            {
                                icon: "view_list",
                                tooltip: "Containers"
                            },
                            {
                                icon: "account_tree",
                                tooltip: "Compose projects"
                            }
                        ]
                        currentIndex: root.groupByCompose ? 1 : 0
                        onSelectionChanged: (index, selected) => {
                            if (!selected)
                                return;
                            root.setGroupByCompose(index === 1);
                        }
                    }
                }

                MessageCard {
                    width: parent.width
                    visible: !popout.available
                    iconName: "error"
                    heading: "Docker not available"
                    hint: "Make sure the daemon is running and your user can access it."
                }

                MessageCard {
                    width: parent.width
                    visible: popout.available && !popout.hasContainers
                    iconName: "deployed_code"
                    heading: "No containers"
                }

                DListView {
                    id: containerList
                    width: parent.width
                    height: Math.min(contentHeight, root.maxListHeight)
                    spacing: Theme.groupedListGap
                    clip: true
                    visible: popout.available && popout.hasContainers && !root.groupByCompose
                    model: ScriptModel {
                        values: globalContainers.value
                        objectProp: "id"
                    }
                    Component.onCompleted: root.containerListView = containerList

                    delegate: ContainerEntry {
                        required property var modelData
                        required property int index

                        width: containerList.width
                        containerData: modelData
                        firstInGroup: index === 0
                        lastInGroup: index === containerList.count - 1
                    }
                }

                DListView {
                    id: projectList
                    width: parent.width
                    height: Math.min(contentHeight, root.maxListHeight)
                    spacing: Theme.groupedListGap
                    clip: true
                    visible: popout.available && popout.hasContainers && root.groupByCompose
                    model: ScriptModel {
                        values: globalComposeProjects.value
                        objectProp: "name"
                    }
                    Component.onCompleted: root.projectListView = projectList

                    delegate: ProjectEntry {
                        required property var modelData
                        required property int index

                        width: projectList.width
                        projectData: modelData
                        firstInGroup: index === 0
                        lastInGroup: index === projectList.count - 1
                    }
                }
            }
        }
    }

    popoutWidth: 400
}

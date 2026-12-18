/*
** Copyright (C) 2023 Victron Energy B.V.
** See LICENSE.txt for license information.
*/

import QtQuick
import Victron.VenusOS

Page {
	id: root

	readonly property bool _updateAvailable: !!Global.firmwareUpdate.onlineAvailableVersion && !Global.firmwareUpdate.checkingForUpdate
	// SFK compatibility check
	readonly property string sfkServiceUid: BackendConnection.serviceUidFromName("com.victronenergy.sfksettings", 0)
	readonly property bool sfkServiceAvailable: sfkServiceModel.count > 0 && sfkServiceModel.firstUid === sfkServiceUid
	readonly property string firmwareSelection: JSON.stringify([
		Global.firmwareUpdate.onlineAvailableVersion, availableBuild.value,
		releaseType.value, imageType.value
	])
	property string _sfkCheckId
	property string _sfkTargetVersion
	property string _sfkFirmwareSelection

	onSfkServiceAvailableChanged: {
		if (sfkCheckTimer.running) {
			root.finishSFKCompatibilityCheck("error", "")
		}
	}
	onFirmwareSelectionChanged: {
		if (sfkCheckTimer.running) {
			root.finishSFKCompatibilityCheck("error", "")
		}
	}
	onIsCurrentPageChanged: {
		if (!isCurrentPage) {
			sfkCheckTimer.stop()
			_sfkCheckId = ""
		}
	}

	function checkSFKCompatibility() {
		if (!root.isCurrentPage || !root._updateAvailable
				|| Global.firmwareUpdate.busy || sfkCheckTimer.running) {
			return
		}

		// Remember which firmware this request is checking.
		_sfkTargetVersion = Global.firmwareUpdate.onlineAvailableVersion
		_sfkFirmwareSelection = firmwareSelection
		if (!BackendConnection.ready) {
			finishSFKCompatibilityCheck("error", "")
			return
		}
		// The SFK UI may remain installed after the driver has been uninstalled.
		if (!root.sfkServiceAvailable) {
			Global.firmwareUpdate.installUpdate(VenusOS.Firmware_UpdateType_Online)
			return
		}

		// A unique ID prevents an old reply from approving a later request.
		_sfkCheckId = Date.now().toString() + "-" + Math.random().toString(36).slice(2)
		sfkCheckTimer.start()
		if (!sfkCompatibilityCheck.valid || !sfkCompatibilityResult.valid) {
			finishSFKCompatibilityCheck("error", "")
			return
		}
		sfkCompatibilityCheck.setValue(JSON.stringify({
			id: _sfkCheckId,
			target: _sfkTargetVersion
		}))
	}

	function finishSFKCompatibilityCheck(status, driverVersion) {
		sfkCheckTimer.stop()
		_sfkCheckId = ""
		if (!root.isCurrentPage) {
			return
		}
		if (!BackendConnection.ready || !root.sfkServiceAvailable
				|| _sfkFirmwareSelection !== firmwareSelection
				|| !root._updateAvailable || Global.firmwareUpdate.busy) {
			status = "error"
		}

		// Start installation only after all guards and the backend check pass.
		if (status === "compatible") {
			Global.firmwareUpdate.installUpdate(VenusOS.Firmware_UpdateType_Online)
		} else {
			Global.dialogLayer.open(sfkCompatibilityDialog, {
				compatibilityStatus: status,
				targetVersion: _sfkTargetVersion,
				driverVersion: driverVersion
			})
		}
	}

	FilteredServiceModel {
		id: sfkServiceModel
		serviceTypes: ["sfksettings"]
	}

	Connections {
		target: BackendConnection
		function onReadyChanged() {
			if (!BackendConnection.ready && sfkCheckTimer.running) {
				root.finishSFKCompatibilityCheck("error", "")
			}
		}
	}

	VeQuickItem {
		id: sfkCompatibilityCheck
		uid: {
			if (root.sfkServiceAvailable) {
				return root.sfkServiceUid + "/System/SFKVenusCompatibilityCheck"
			} else {
				return ""
			}
		}
	}
	VeQuickItem {
		id: sfkCompatibilityResult
		uid: {
			if (root.sfkServiceAvailable) {
				return root.sfkServiceUid + "/System/SFKVenusCompatibilityResult"
			} else {
				return ""
			}
		}
		onValueChanged: {
			if (!sfkCheckTimer.running || !valid || !value) {
				return
			}
			try {
				const result = JSON.parse(value)
				if (result.id === root._sfkCheckId && result.target === root._sfkTargetVersion) {
					root.finishSFKCompatibilityCheck(result.status, result.driver || "")
				}
			} catch (e) {
				console.warn("Invalid SFK compatibility result:", e)
			}
		}
	}
	VeQuickItem {
		id: availableBuild
		uid: Services.platform.serviceUid + "/Firmware/Online/AvailableBuild"
	}
	VeQuickItem {
		id: releaseType
		uid: Services.settings.serviceUid + "/Settings/System/ReleaseType"
	}
	VeQuickItem {
		id: imageType
		uid: Services.settings.serviceUid + "/Settings/System/ImageType"
	}

	Timer {
		id: sfkCheckTimer
		interval: 30000
		onTriggered: root.finishSFKCompatibilityCheck("error", "")
	}

	Component {
		id: sfkCompatibilityDialog

		ModalWarningDialog {
			property string compatibilityStatus
			property string targetVersion
			property string driverVersion

			title: qsTr("SFK driver compatibility")
			description: {
				if (compatibilityStatus === "driver_update_required") {
					var venusVersion = targetVersion
					if (venusVersion.indexOf("v") !== 0) {
						venusVersion = "v" + venusVersion
					}
					if (driverVersion.indexOf(",") !== -1) {
						return qsTr("Compatible SFK drivers (%1) are available for Venus OS %2. Install any matching driver, then retry the Venus OS update.").arg(driverVersion).arg(venusVersion)
					} else {
						return qsTr("Compatible SFK driver %1 is available for Venus OS %2. Install the matching driver, then retry the Venus OS update.").arg(driverVersion).arg(venusVersion)
					}
				} else if (compatibilityStatus === "unavailable") {
					return qsTr("A compatible SFK driver is not yet available for Venus OS %1. The Venus OS update is blocked.").arg(targetVersion)
				} else {
					return qsTr("Unable to verify SFK driver compatibility. Check your connection and retry the Venus OS update.")
				}
			}
			acceptText: {
				if (compatibilityStatus === "driver_update_required") {
					return qsTr("SFK driver updates")
				} else if (compatibilityStatus === "unavailable") {
					return CommonWords.ok
				} else {
					return qsTr("Retry")
				}
			}
			dialogDoneOptions: {
				if (compatibilityStatus === "unavailable") {
					return VenusOS.ModalDialog_DoneOptions_OkOnly
				} else {
					return VenusOS.ModalDialog_DoneOptions_OkAndCancel
				}
			}
			onAccepted: {
				if (compatibilityStatus === "driver_update_required") {
					Qt.callLater(function() {
						Global.pageManager.pushPage("/pages/settings/devicelist/battery/PageSettingsSFKUpdateDriver.qml", {
							title: qsTr("Update SFK Driver"),
							bindPrefix: root.sfkServiceUid
						})
					})
				} else if (compatibilityStatus !== "unavailable") {
					Qt.callLater(root.checkSFKCompatibility)
				}
			}
		}
	}
	//End of SFK compatibility check

	GradientListView {
		id: settingsListView

		model: VisibleItemModel {

			ListRadioButtonGroup {
				//% "Auto update"
				text: qsTrId("settings_auto_update")
				dataItem.uid: Services.settings.serviceUid + "/Settings/System/AutoUpdate"
				writeAccessLevel: VenusOS.User_AccessType_User
				optionModel: [
					{ display: CommonWords.disabled, value: VenusOS.Firmware_AutoUpdate_Disabled },
					//% "Check only"
					{ display: qsTrId("settings_firmware_check_only"), value: VenusOS.Firmware_AutoUpdate_CheckOnly },
					//% "Check and update"
					{ display: qsTrId("settings_firmware_check_and_update"), value: VenusOS.Firmware_AutoUpdate_CheckAndUpdate, readOnly: Services.platform.isContainer }
				]
			}

			ListRadioButtonGroup {
				//% "Update feed"
				text: qsTrId("settings_update_feed")
				dataItem.uid: Services.settings.serviceUid + "/Settings/System/ReleaseType"
				optionModel: [
					//% "Official release"
					{ display: qsTrId("settings_firmware_official_release"), value: FirmwareUpdater.FirmwareRelease },
					//% "Beta release"
					{ display: qsTrId("settings_firmware_beta_release"), value: FirmwareUpdater.FirmwareCandidate },
					//: Select the 'Testing' update feed
					//% "Testing (Victron internal)"
					{ display: qsTrId("settings_firmware_testing_internal"), value: FirmwareUpdater.FirmwareTesting, readOnly: !Services.settings.canAccess(VenusOS.User_AccessType_Service) },
					//: Select the 'Develop' update feed
					//% "Develop (Victron internal)"
					{ display: qsTrId("settings_firmware_develop_internal"), value: FirmwareUpdater.FirmwareDevelop, readOnly: true },
				]
			}

			ListRadioButtonGroup {
				text: CommonWords.image_type
				dataItem.uid: Services.settings.serviceUid + "/Settings/System/ImageType"
				preferredVisible: largeImageSupport.value === 1 && !Services.platform.isContainer
				optionModel: [
					{ display: CommonWords.firmware_type_normal, value: FirmwareUpdater.ImageTypeNormal },
					{ display: CommonWords.firmware_type_large, value: FirmwareUpdater.ImageTypeLarge },
				]

				VeQuickItem {
					id: largeImageSupport
					uid: Services.platform.serviceUid + "/Firmware/LargeImageSupport"
				}
			}

			ListFirmwareCheckButton {
				//% "Check for updates"
				text: qsTrId("settings_firmware_check_for_updates")
				updateType: VenusOS.Firmware_UpdateType_Online
				interactive: !Global.firmwareUpdate.checkingForUpdate && !sfkCheckTimer.running
			}

			ListInfoLabel {
				text: qsTr("Checking SFK driver compatibility...")
				preferredVisible: sfkCheckTimer.running
			}

			ListButton {
				//% "Update available"
				text: qsTrId("settings_firmware_update_available")
				secondaryText: {
					if (Global.firmwareUpdate.state === FirmwareUpdater.DownloadingAndInstalling) {
						if (progress.value) {
							//: Firmware update progress. %1 = firmware version, %2 = current update progress
							//% "Installing %1 %2%"
							return qsTrId("settings_firmware_online_installing_progress").arg(Global.firmwareUpdate.onlineAvailableVersion).arg(progress.value)
						}
						//: %1 = firmware version
						//% "Installing %1..."
						return qsTrId("settings_firmware_online_installing").arg(Global.firmwareUpdate.onlineAvailableVersion)
					} else {
						return CommonWords.update_to_version.arg(Global.firmwareUpdate.onlineAvailableVersion)
					}
				}

				interactive: !Global.firmwareUpdate.busy && !sfkCheckTimer.running
				writeAccessLevel: VenusOS.User_AccessType_User
				preferredVisible: root._updateAvailable && !Services.platform.isContainer
				onClicked: {
					root.checkSFKCompatibility()
				}

				VeQuickItem {
					id: progress
					uid: Services.platform.serviceUid + "/Firmware/Progress"
				}
			}

			ListInfoLabel {
				//: %1 = firmware version
				//% "%1 is available. To update, pull the new container image."
				text: qsTrId("settings_firmware_container_update_available").arg(Global.firmwareUpdate.onlineAvailableVersion)
				preferredVisible: root._updateAvailable && Services.platform.isContainer
			}

			ListText {
				//% "Update build date/time"
				text: qsTrId("settings_firmware_update_build_date_time")
				dataItem.uid: Services.platform.serviceUid + "/Firmware/Online/AvailableBuild"
				preferredVisible: root._updateAvailable
					&& Services.settings.canAccess(VenusOS.User_AccessType_SuperUser)
			}
		}
	}
}

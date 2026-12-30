package com.friendsheet.journal

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var documents: CopyDocuments? = null
    private var backupDocuments: BackupDocuments? = null
    private var background: BackgroundChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val startForResult = { intent: Intent, requestCode: Int -> startActivityForResult(intent, requestCode) }
        // The system "open" window for the first version's copy (ISSUE-005).
        documents = CopyDocuments(applicationContext, messenger, startForResult)
        // The backup's "save as" windows and writes, and the data lock with the background backup (ISSUE-006).
        backupDocuments = BackupDocuments(applicationContext, messenger, startForResult)
        background = BackgroundChannel(applicationContext, messenger)
        // "Czas na działanie" for the bar with "Cofnij" (ISSUE-010).
        AccessibilityTime(applicationContext, messenger)
        // The 2048 px JPEG without EXIF the app keeps of a picked photo (ISSUE-017, vault ADR-005).
        PhotoPreparation(messenger)
        // The screen stays on while the journal is shown to others (ISSUE-020).
        ScreenOn(this, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // An engine destroyed in the middle of an import or a backup must not keep the data lock.
        background?.releaseLock()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (documents?.onActivityResult(requestCode, resultCode, data) == true) return
        if (backupDocuments?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}

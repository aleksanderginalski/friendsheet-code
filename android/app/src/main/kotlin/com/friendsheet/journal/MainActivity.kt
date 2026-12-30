package com.friendsheet.journal

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var documents: CopyDocuments? = null
    private var backupDocuments: BackupDocuments? = null
    private var background: BackgroundChannel? = null
    private var birthdays: WidgetChannel? = null

    /** The app is opened anew, not brought back by Android with the intent it was once started with. */
    private var fresh = false

    override fun onCreate(savedInstanceState: Bundle?) {
        fresh = savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0
        super.onCreate(savedInstanceState)
    }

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
        // The birthdays on the home screen, and the person touched there (ISSUE-021).
        birthdays = WidgetChannel(applicationContext, messenger).also { if (fresh) it.touched(intent) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        birthdays?.touched(intent)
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

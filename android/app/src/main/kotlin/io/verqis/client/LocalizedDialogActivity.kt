package io.verqis.client

import android.app.AlertDialog
import android.content.Context
import androidx.activity.ComponentActivity

/** A screen that is one dialog in the application language, and closing the dialog ends the screen. */
abstract class LocalizedDialogActivity : ComponentActivity() {

    private var dialog: AlertDialog? = null

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase.localized())
    }

    protected fun showDialog(builder: AlertDialog.Builder) {
        dialog = builder.setOnDismissListener { finish() }.show()
    }

    /** A dialog taken down with the screen, on a rotation among others, must not finish its successor. */
    override fun onDestroy() {
        dialog?.setOnDismissListener(null)
        dialog?.dismiss()
        dialog = null
        super.onDestroy()
    }
}

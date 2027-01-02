package com.ballshank.commute_guardian

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The ride as a line in the Travel Mode notification, on Android 16 and later.
 *
 * IT REDRAWS THE PLUGIN'S NOTIFICATION AND OWNS NONE. The plugin made it, keeps
 * the service alive with it, and wired the "I'm awake" button into it. So this
 * takes the notification that is showing, changes the words and the style, and
 * puts it back under the same id. Whenever that does not work, what the plugin
 * drew is still there.
 */
object RideCard {
    private const val TAG = "RideCard"

    /** Notification.EXTRA_REQUEST_PROMOTED_ONGOING, which the SDK names from 36.1. */
    private const val REQUEST_PROMOTED = "android.requestPromotedOngoing"

    /** One station. The phone counts in whole numbers and a train does not. */
    private const val STATION = 100

    /** With more parts than this the gaps would eat the line. */
    private const val MOST_PARTS = 12

    private val main = Handler(Looper.getMainLooper())

    fun attach(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "commute_guardian/ride_card")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        forget()
                        result.success(
                            try {
                                show(context, call.arguments as Map<*, *>, tries = 15)
                            } catch (e: Exception) {
                                Log.w(TAG, "no card", e)
                                "no"
                            },
                        )
                    }
                    "end" -> {
                        forget()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Drops a card that still waits, so that an old one never covers a new one. */
    fun forget() = main.removeCallbacksAndMessages(null)

    private fun show(context: Context, card: Map<*, *>, tries: Int): String {
        val manager = context.getSystemService(NotificationManager::class.java)
        val showing = manager.activeNotifications.firstOrNull {
            it.notification.flags and Notification.FLAG_FOREGROUND_SERVICE != 0
        } ?: return if (Build.VERSION.SDK_INT >= 34) "gone" else "no"
        if (Build.VERSION.SDK_INT < 36) return "no"
        // THE PLUGIN ANSWERS BEFORE IT HAS DRAWN. Redrawn too soon, this would
        // put back a notification without the button that stops the alarm. So it
        // waits for the right number of buttons, and without them it draws
        // nothing.
        val buttons = showing.notification.actions?.size ?: 0
        if (buttons != (card["buttons"] as Number).toInt()) {
            if (tries > 0) {
                main.postDelayed({
                    try {
                        show(context, card, tries - 1)
                    } catch (e: Exception) {
                        Log.w(TAG, "no card", e)
                    }
                }, 100)
            }
            return "drawn"
        }
        draw(context, manager, showing, card)
        return "drawn"
    }

    @RequiresApi(36)
    private fun draw(
        context: Context,
        manager: NotificationManager,
        showing: StatusBarNotification,
        card: Map<*, *>,
    ) {
        val night = context.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val colors = (card[if (night) "dark" else "light"] as String)
            .split(",")
            .mapNotNull { it.toLongOrNull()?.toInt() }
        if (colors.isEmpty()) return
        val place = (card["place"] as Number).toDouble()
        val here = colors[place.toInt().coerceIn(0, colors.size - 1)]
        val bell = (card["bell"] as Number).toInt()
        val minutes = (card["minutes"] as Number?)?.toInt()

        fun icon(id: Int, color: Int) =
            Icon.createWithResource(context, id).setTint(color)

        val style = Notification.ProgressStyle()
            .setStyledByProgress(true)
            .setProgress((place * STATION).toInt())
            .setProgressTrackerIcon(icon(R.drawable.ic_ride_here, here))
            .setProgressEndIcon(icon(R.drawable.ic_ride_end, colors.last()))
        if (colors.size <= MOST_PARTS) {
            for (color in colors) {
                style.addProgressSegment(
                    Notification.ProgressStyle.Segment(STATION).setColor(color),
                )
            }
        } else {
            // A long ride is one part for each line.
            var from = 0
            for (i in 1..colors.size) {
                if (i < colors.size && colors[i] == colors[from]) continue
                style.addProgressSegment(
                    Notification.ProgressStyle.Segment((i - from) * STATION)
                        .setColor(colors[from]),
                )
                from = i
            }
        }
        if (bell > 0) {
            style.addProgressPoint(
                Notification.ProgressStyle.Point(bell * STATION)
                    .setColor(colors[bell.coerceAtMost(colors.size - 1)]),
            )
        }

        val builder = Notification.Builder.recoverBuilder(context, showing.notification)
            .setContentTitle(card["title"] as String)
            .setContentText(card["text"] as String)
            .setStyle(style)
            .setColor(here)
            .setOnlyAlertOnce(true)
            // The few letters in the status bar.
            .setShortCriticalText(
                when {
                    card["waking"] == true -> "Wake up"
                    minutes != null -> "$minutes min"
                    else -> null
                },
            )
        builder.extras.putBoolean(REQUEST_PROMOTED, true)
        manager.notify(showing.tag, showing.id, builder.build())
    }
}

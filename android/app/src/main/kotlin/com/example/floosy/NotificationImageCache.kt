package com.example.floosy

import android.content.Context
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import java.io.StringReader
import java.io.StringWriter
import java.math.BigDecimal

/** Repairs the former bitmap-per-alarm cache without parsing millions of boxed
 * numbers or touching the encrypted ledger. Existing alarm IDs/actions survive.
 * Run before calling the notifications plugin, on a background worker.
 */
internal object NotificationImageCache {
    fun compact(context: Context): Int {
        val preferences = context.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE)
        val original = preferences.getString("scheduled_notifications", null) ?: return 0
        val output = StringWriter()
        var removed = 0
        JsonReader(StringReader(original)).use { reader ->
            JsonWriter(output).use { writer ->
                fun copyValue() {
                    when (reader.peek()) {
                        JsonToken.BEGIN_OBJECT -> {
                            reader.beginObject()
                            writer.beginObject()
                            while (reader.hasNext()) {
                                val name = reader.nextName()
                                writer.name(name)
                                if (name == "largeIcon" && reader.peek() == JsonToken.BEGIN_ARRAY) {
                                    reader.skipValue()
                                    writer.nullValue()
                                    removed++
                                } else {
                                    copyValue()
                                }
                            }
                            reader.endObject()
                            writer.endObject()
                        }
                        JsonToken.BEGIN_ARRAY -> {
                            reader.beginArray()
                            writer.beginArray()
                            while (reader.hasNext()) copyValue()
                            reader.endArray()
                            writer.endArray()
                        }
                        JsonToken.STRING -> writer.value(reader.nextString())
                        JsonToken.NUMBER -> writer.value(BigDecimal(reader.nextString()))
                        JsonToken.BOOLEAN -> writer.value(reader.nextBoolean())
                        JsonToken.NULL -> { reader.nextNull(); writer.nullValue() }
                        else -> error("Unexpected notification cache token")
                    }
                }
                copyValue()
            }
        }
        if (removed > 0 && preferences.getString("scheduled_notifications", null) == original) {
            check(preferences.edit().putString("scheduled_notifications", output.toString()).commit())
        }
        return removed
    }
}

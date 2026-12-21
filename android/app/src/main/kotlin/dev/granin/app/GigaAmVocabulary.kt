package dev.granin.app

internal object GigaAmVocabulary {
    fun parse(model: ByteArray): List<String> {
        val pieces = mutableListOf<String>()
        val reader = ProtoReader(model, model.size)
        while (reader.hasRemaining) {
            val tag = reader.readVarint()
            if (tag == 10L) {
                val end = reader.readFieldEnd()
                val entry = ProtoReader(model, end, reader.offset)
                pieces.add(readPiece(entry))
                reader.offset = end
            } else {
                reader.skip(tag)
            }
        }
        check(pieces.size == 1024)
        return pieces
    }

    private fun readPiece(entry: ProtoReader): String {
        while (entry.hasRemaining) {
            val tag = entry.readVarint()
            if (tag == 10L) return entry.readString()
            entry.skip(tag)
        }
        error("Missing SentencePiece text")
    }

    // ModelProto.pieces and SentencePiece.piece are both field 1, encoded as length-delimited data.
    private class ProtoReader(private val bytes: ByteArray, private val end: Int, var offset: Int = 0) {
        val hasRemaining: Boolean get() = offset < end

        fun readVarint(): Long {
            var value = 0L
            for (shift in 0..63 step 7) {
                check(hasRemaining)
                val byte = bytes[offset++].toInt() and 0xff
                value = value or ((byte and 0x7f).toLong() shl shift)
                if (byte < 0x80) return value
            }
            error("Invalid tokenizer varint")
        }

        fun readFieldEnd(): Int {
            val length = readVarint()
            check(length in 0..(end - offset).toLong())
            return offset + length.toInt()
        }

        fun readString(): String {
            val finish = readFieldEnd()
            return bytes.decodeToString(offset, finish, throwOnInvalidSequence = true)
        }

        fun skip(tag: Long) {
            when ((tag and 7).toInt()) {
                0 -> readVarint()
                1 -> offset += 8
                2 -> offset = readFieldEnd()
                5 -> offset += 4
                else -> error("Unknown tokenizer wire type")
            }
            check(offset <= end)
        }
    }
}

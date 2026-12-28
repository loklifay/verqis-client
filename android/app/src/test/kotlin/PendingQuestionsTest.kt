import android.os.Bundle
import io.verqis.client.flutter.NoAnswerException
import io.verqis.client.flutter.PendingQuestions
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class PendingQuestionsTest {

    private val questions = PendingQuestions()

    private fun reply(text: String) = Bundle().apply { putString("answer", text) }

    @Test
    fun `an answer reaches the question it names`() = runBlocking {
        val answer = questions.ask(1_000) { question -> questions.answer(question, reply("here")) }

        assertEquals("here", answer.getString("answer"))
        assertTrue(questions.isEmpty)
    }

    @Test
    fun `a question past its deadline leaves nothing waiting and its late answer is dropped`() = runBlocking {
        var asked = -1

        val failure = runCatching { questions.ask(20) { asked = it } }.exceptionOrNull()

        assertTrue(failure is NoAnswerException && failure.expired)
        assertTrue(questions.isEmpty)
        assertFalse(questions.answer(asked, reply("late")))
    }

    @Test
    fun `a side that went away fails every question still waiting`() = runBlocking {
        val first = async { runCatching { questions.ask(5_000) {} }.exceptionOrNull() }
        val second = async { runCatching { questions.ask(5_000) {} }.exceptionOrNull() }
        yield()

        questions.failAll("gone")

        listOf(first.await(), second.await()).forEach { failure ->
            assertTrue(failure is NoAnswerException && !failure.expired)
        }
        assertTrue(questions.isEmpty)
    }

    @Test
    fun `a caller that stops waiting takes its question with it`() = runBlocking {
        val waiting = launch { questions.ask(5_000) {} }
        yield()
        assertFalse(questions.isEmpty)

        waiting.cancel()
        waiting.join()

        assertTrue(questions.isEmpty)
    }
}

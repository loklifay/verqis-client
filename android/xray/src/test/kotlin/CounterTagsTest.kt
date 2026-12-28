package io.verqis.client.xray

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class CounterTagsTest {

    @Test
    fun `every server a balancer may pick is the tunnel`() {
        val tags = CounterTags.of(
            JSONObject(
                """{
                  "inbounds": [{"protocol": "tun", "tag": "tun-in"}],
                  "outbounds": [
                    {"protocol": "vless", "tag": "cand-01"},
                    {"protocol": "hysteria", "tag": "cand-02"},
                    {"protocol": "freedom", "tag": "direct"},
                    {"protocol": "blackhole", "tag": "block"},
                    {"protocol": "dns", "tag": "dns-out"}
                  ]
                }"""
            )
        )

        assertEquals(listOf("cand-01", "cand-02"), tags.tunnel)
        assertEquals(listOf("direct"), tags.bypass)
        assertEquals(listOf("direct", "block", "dns-out"), tags.elsewhere)
        assertEquals("tun-in", tags.inbound)
    }

    @Test
    fun `an outbound that ends here is not the tunnel in whatever case it is written`() {
        val tags = CounterTags.of(
            JSONObject(
                """{
                  "outbounds": [
                    {"protocol": "VLESS", "tag": "proxy"},
                    {"protocol": "Freedom", "tag": "direct"},
                    {"protocol": "DNS", "tag": "dns-out"}
                  ]
                }"""
            )
        )

        assertEquals(listOf("proxy"), tags.tunnel)
    }

    @Test
    fun `a chain counts its exit alone`() {
        val tags = CounterTags.of(
            JSONObject(
                """{
                  "inbounds": [{"protocol": "socks", "tag": "socks-in"}],
                  "outbounds": [
                    {"protocol": "vless", "tag": "proxy", "streamSettings": {"sockopt": {"dialerProxy": "entry~2"}}},
                    {"protocol": "vless", "tag": "entry~2", "streamSettings": {"sockopt": {"dialerProxy": "entry"}}},
                    {"protocol": "vless", "tag": "entry"},
                    {"protocol": "freedom", "tag": "direct-dpi"}
                  ]
                }"""
            )
        )

        assertEquals(listOf("proxy"), tags.tunnel)
        assertEquals(listOf("entry~2", "entry", "direct-dpi"), tags.elsewhere)
        assertEquals("", tags.inbound)
    }

    @Test
    fun `a selector counts as the tunnel on a server, past it when direct, and as neither when blocked`() {
        val tags = CounterTags.of(
            JSONObject(
                """{
                  "inbounds": [{"protocol": "tun", "tag": "tun-in"}],
                  "outbounds": [
                    {"protocol": "vless", "tag": "proxy"},
                    {"protocol": "freedom", "tag": "direct"},
                    {"protocol": "vless", "tag": "sel-work"},
                    {"protocol": "Freedom", "tag": "sel-home"},
                    {"protocol": "blackhole", "tag": "sel-ads"},
                    {"protocol": "freedom", "tag": "block", "settings": {"firewall": [{"action": "block"}]}}
                  ]
                }"""
            )
        )

        assertEquals(listOf("proxy", "sel-work"), tags.tunnel)
        assertEquals(listOf("direct", "sel-home"), tags.bypass)
        assertEquals(listOf("direct", "sel-home", "sel-ads", "block"), tags.elsewhere)
    }

    @Test
    fun `the session goes by the servers Dart names, by all of them where it names none`() {
        val document = JSONObject(
            """{
              "outbounds": [
                {"protocol": "vless", "tag": "cand-01"},
                {"protocol": "vless", "tag": "cand-02"},
                {"protocol": "vless", "tag": "sel-work"},
                {"protocol": "freedom", "tag": "direct"}
              ]
            }"""
        )

        val balanced = CounterTags.of(document, listOf("cand-01", "cand-02"))
        assertEquals(listOf("cand-01", "cand-02"), balanced.own)
        assertEquals(listOf("cand-01", "cand-02", "sel-work"), balanced.tunnel)
        assertEquals(balanced.tunnel, CounterTags.of(document).own)
        assertEquals(balanced.tunnel, CounterTags.of(document, listOf("direct")).own)
    }

    @Test
    fun `a tag a server shares with a local outbound is the tunnel's, and a repeated one stays repeated`() {
        val tags = CounterTags.of(
            JSONObject(
                """{
                  "outbounds": [
                    {"protocol": "vless", "tag": "proxy"},
                    {"protocol": "freedom", "tag": "proxy"},
                    {"protocol": "vless", "tag": "proxy"},
                    {"protocol": "dns", "tag": "dns-out"},
                    {"protocol": "dns", "tag": "dns-out"}
                  ]
                }"""
            )
        )

        assertEquals(listOf("proxy", "proxy"), tags.tunnel)
        assertEquals(listOf("dns-out", "dns-out"), tags.elsewhere)
    }
}

// Package dnspad pads a query sent over an encrypted transport, RFC 7830, so
// its length stops naming the name inside, and takes the padding and any OPT
// record it had to add back out of the answer before a stub sees it.
package dnspad

import (
	"golang.org/x/net/dns/dnsmessage"
)

// Block is the query block length RFC 8467 recommends to a client.
const Block = 128

// optionPadding is the EDNS(0) option code of RFC 7830.
const optionPadding = 12

// payloadSize is advertised by an OPT record added for padding alone.
const payloadSize = 1232

// Query answers [query] padded to a multiple of [Block], and whether an OPT
// record had to be added for it, which [Answer] then removes again.
func Query(query []byte) (padded []byte, addedOption bool, err error) {
	var message dnsmessage.Message
	if err := message.Unpack(query); err != nil {
		return nil, false, err
	}
	_, body := optionOf(message.Additionals)
	if body == nil {
		var header dnsmessage.ResourceHeader
		if err := header.SetEDNS0(payloadSize, dnsmessage.RCodeSuccess, false); err != nil {
			return nil, false, err
		}
		body = &dnsmessage.OPTResource{}
		message.Additionals = append(message.Additionals, dnsmessage.Resource{Header: header, Body: body})
		addedOption = true
	}
	body.Options = append(withoutPadding(body.Options), dnsmessage.Option{Code: optionPadding})

	bare, err := message.Pack()
	if err != nil {
		return nil, false, err
	}
	body.Options[len(body.Options)-1].Data = make([]byte, (Block-len(bare)%Block)%Block)
	padded, err = message.Pack()
	if err != nil {
		return nil, false, err
	}
	return padded, addedOption, nil
}

// Answer takes the padding out of [answer], and its OPT record too when
// [addedOption]: a stub that sent none must get none back (RFC 6891 §7). An
// answer with nothing to take out is returned as it came.
func Answer(answer []byte, addedOption bool) ([]byte, error) {
	var message dnsmessage.Message
	if err := message.Unpack(answer); err != nil {
		return nil, err
	}
	option, body := optionOf(message.Additionals)
	if body == nil {
		return answer, nil
	}
	if addedOption {
		message.Additionals = append(message.Additionals[:option], message.Additionals[option+1:]...)
	} else {
		kept := withoutPadding(body.Options)
		if len(kept) == len(body.Options) {
			return answer, nil
		}
		body.Options = kept
	}
	return message.Pack()
}

func optionOf(additionals []dnsmessage.Resource) (int, *dnsmessage.OPTResource) {
	for index, resource := range additionals {
		if body, ok := resource.Body.(*dnsmessage.OPTResource); ok {
			return index, body
		}
	}
	return -1, nil
}

func withoutPadding(options []dnsmessage.Option) []dnsmessage.Option {
	kept := make([]dnsmessage.Option, 0, len(options))
	for _, option := range options {
		if option.Code != optionPadding {
			kept = append(kept, option)
		}
	}
	return kept
}

// Package utf8safe replaces invalid UTF-8 in the strings the gateway sends to console.
//
// Proto3 refuses to marshal a string field holding invalid UTF-8, and the gateway passes text it doesn't control
// (Substrate and VM error messages, command output, headers) into such fields. One bad byte would fail the whole
// call, and on the tunnel tear the tunnel down, so console sees "context canceled" instead of the real answer.
// Bytes fields are left alone: they carry binary on purpose.
package utf8safe

import (
	"context"
	"strings"
	"unicode/utf8"

	"google.golang.org/grpc"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protoreflect"
)

// String returns s with each run of invalid UTF-8 replaced by U+FFFD.
func String(s string) string {
	if utf8.ValidString(s) {
		return s
	}
	return strings.ToValidUTF8(s, "�")
}

// Message fixes every string field of m in place, nested messages, lists and map keys and values included. An Any's
// type URL is fixed like any string, and its value left as it is: those are bytes marshaled already, and marshaling
// refuses invalid UTF-8, so they hold none.
func Message(m proto.Message) {
	if m == nil {
		return
	}
	message(m.ProtoReflect())
}

func message(m protoreflect.Message) {
	if !m.IsValid() {
		return
	}
	m.Range(func(fd protoreflect.FieldDescriptor, v protoreflect.Value) bool {
		switch {
		case fd.IsList():
			l := v.List()
			for i := 0; i < l.Len(); i++ {
				switch fd.Kind() {
				case protoreflect.StringKind:
					if s := l.Get(i).String(); !utf8.ValidString(s) {
						l.Set(i, protoreflect.ValueOfString(String(s)))
					}
				case protoreflect.MessageKind, protoreflect.GroupKind:
					message(l.Get(i).Message())
				}
			}
		case fd.IsMap():
			fixMap(fd, v.Map())
		case fd.Kind() == protoreflect.StringKind:
			if s := v.String(); !utf8.ValidString(s) {
				m.Set(fd, protoreflect.ValueOfString(String(s)))
			}
		case fd.Kind() == protoreflect.MessageKind || fd.Kind() == protoreflect.GroupKind:
			message(v.Message())
		}
		return true
	})
}

func fixMap(fd protoreflect.FieldDescriptor, mp protoreflect.Map) {
	// Collected first and applied after the range: a map mustn't change while it's being ranged over.
	type entry struct {
		old, fixed protoreflect.MapKey
		val        protoreflect.Value
	}
	var fixes []entry
	mp.Range(func(k protoreflect.MapKey, v protoreflect.Value) bool {
		e := entry{old: k, fixed: k, val: v}
		changed := false
		switch fd.MapValue().Kind() {
		case protoreflect.StringKind:
			if s := v.String(); !utf8.ValidString(s) {
				e.val, changed = protoreflect.ValueOfString(String(s)), true
			}
		case protoreflect.MessageKind, protoreflect.GroupKind:
			message(v.Message())
		}
		if fd.MapKey().Kind() == protoreflect.StringKind {
			if s := k.String(); !utf8.ValidString(s) {
				e.fixed, changed = protoreflect.ValueOfString(String(s)).MapKey(), true
			}
		}
		if changed {
			fixes = append(fixes, e)
		}
		return true
	})
	for _, e := range fixes {
		mp.Clear(e.old)
		mp.Set(e.fixed, e.val)
	}
}

// Error returns err with its status message and details fixed, or err itself when nothing needs fixing.
func Error(err error) error {
	st, ok := status.FromError(err)
	if !ok || st == nil {
		return err
	}
	p := st.Proto()
	before := proto.Clone(p)
	Message(p)
	if proto.Equal(before, p) {
		return err
	}
	return status.FromProto(p).Err()
}

// UnaryServerInterceptor fixes the response and error of every unary call.
func UnaryServerInterceptor(ctx context.Context, req any, _ *grpc.UnaryServerInfo, handler grpc.UnaryHandler) (any, error) {
	resp, err := handler(ctx, req)
	if m, ok := resp.(proto.Message); ok {
		Message(m)
	}
	return resp, Error(err)
}

// StreamServerInterceptor fixes every message a streaming call sends, and its error.
func StreamServerInterceptor(srv any, ss grpc.ServerStream, _ *grpc.StreamServerInfo, handler grpc.StreamHandler) error {
	return Error(handler(srv, &serverStream{ServerStream: ss}))
}

type serverStream struct{ grpc.ServerStream }

func (s *serverStream) SendMsg(m any) error {
	if pm, ok := m.(proto.Message); ok {
		Message(pm)
	}
	return s.ServerStream.SendMsg(m)
}

// UnaryClientInterceptor fixes the request of every unary call the gateway makes.
func UnaryClientInterceptor(ctx context.Context, method string, req, reply any, cc *grpc.ClientConn, invoker grpc.UnaryInvoker, opts ...grpc.CallOption) error {
	if m, ok := req.(proto.Message); ok {
		Message(m)
	}
	return invoker(ctx, method, req, reply, cc, opts...)
}

// StreamClientInterceptor fixes every message the gateway sends on a client stream.
func StreamClientInterceptor(ctx context.Context, desc *grpc.StreamDesc, cc *grpc.ClientConn, method string, streamer grpc.Streamer, opts ...grpc.CallOption) (grpc.ClientStream, error) {
	cs, err := streamer(ctx, desc, cc, method, opts...)
	if err != nil {
		return nil, err
	}
	return &clientStream{ClientStream: cs}, nil
}

type clientStream struct{ grpc.ClientStream }

func (s *clientStream) SendMsg(m any) error {
	if pm, ok := m.(proto.Message); ok {
		Message(pm)
	}
	return s.ClientStream.SendMsg(m)
}

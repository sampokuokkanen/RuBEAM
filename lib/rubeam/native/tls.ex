defmodule RuBEAM.Native.Tls do
  @moduledoc """
  TLS for shims/openssl/ssl.rb: OTP's `:ssl` on the sockets of RuBEAM.Native.Tcp, and
  the certificates and keys it takes (`:public_key`).

  The process that owns the socket does the handshake, as ssl wants, and hears nothing
  else until it's over. The socket's table says how far it is, so any process may wait
  for it, with a time limit of its own (`over/2`: net/http's open_timeout).

  ssl is started by the first connection: most programs have none.
  """
  alias RuBEAM.Native.{Deadline, Tcp}
  alias RuBEAM.RubyError

  @doc "An SSLSocket's handle, on its socket's"
  def handle({:tcp, owner, table}), do: {:tls, owner, table, id()}
  def id, do: :erlang.unique_integer([:positive])

  # The contexts this process gave to a socket, the last 200: where one is set up, it's changed
  def take(id) do
    unless taken(id), do: Process.put({__MODULE__, :taken}, [id | Enum.take(Process.get({__MODULE__, :taken}, []), 199)])
    nil
  end

  def taken(id), do: id in Process.get({__MODULE__, :taken}, [])

  # Starts a handshake. ca: DERs, and true for the system's; own: [certificate, [its chain], form, key] or nil
  def start({:tls, owner, table, id} = h, {:sym, side}, host, check_name, verify, depth, ca, own, versions, ciphers, alpn) do
    {:ok, _} = Application.ensure_all_started(:ssl)
    plain = {:tcp, owner, table}

    # (what came before is no part of TLS: whoever is in between could have put it there)
    if Tcp.buffer(plain) != "", do: error!("SSL_#{side}: the other side sent data before the handshake")

    # (a name's last dot, for the root, is no part of it here)
    host = host && String.replace_suffix(host, ".", "")
    peer? = Bitwise.band(verify, 1) == 1
    ip = if host, do: ip(host)
    for_ = if side == "connect", do: :server, else: :client

    options =
      [log_level: :none, versions: Enum.map(versions, &String.to_existing_atom/1), verify: if(peer?, do: :verify_peer, else: :verify_none)] ++
        if(ciphers == nil, do: [], else: [ciphers: ciphers(ciphers, versions)]) ++
        if(own == nil, do: [], else: [certs_keys: [own(own)]]) ++
        if(peer?, do: [cacerts: Enum.flat_map(ca, &elem(trusted(&1, for_), 0)), verify_fun: {&verify/4, {check_name, ca, for_}}] ++ if(depth, do: [depth: depth], else: []), else: [])

    shake =
      if side == "connect" do
        options =
          options ++
            # (what ssl would resume by itself was maybe checked by another context's rules)
            if("tlsv1.2" in versions, do: [reuse_sessions: false], else: []) ++
            [server_name_indication: if(host not in [nil, ""] and ip == nil, do: String.to_charlist(host), else: :disable)] ++
            if(peer?, do: [customize_hostname_check: if(check_name, do: match(), else: [match_fun: fn _, _ -> true end])], else: []) ++
            if(alpn == nil, do: [], else: [alpn_advertised_protocols: alpn])

        # (ssl checks no name for an IP address, nor for a trusted certificate that signed itself)
        fn socket ->
          with {:ok, tls} <- :ssl.connect(socket, options, :infinity) do
            if not (peer? and check_name) or host == nil or match?({:ok, der} when is_binary(der), :ssl.peercert(tls)) and names(elem(:ssl.peercert(tls), 1), host),
              do: {:ok, tls},
              else: (:ssl.close(tls); {:error, :hostname_mismatch})
          end
        end
      else
        options =
          options ++
            if(peer?, do: [fail_if_no_peer_cert: Bitwise.band(verify, 2) == 2], else: []) ++
            if(alpn == nil, do: [], else: [alpn_preferred_protocols: alpn])

        &:ssl.handshake(&1, options, :infinity)
      end

    # (one handshake a socket: of two threads that call connect, the second waits for the first's)
    if :ets.insert_new(table, {:claimed, id}) do
      :ets.insert(table, {:socket, :handshake})
      send(owner, {:handshake, shake})
    else
      if :ets.lookup_element(table, :claimed, 2) != id, do: spoken!(side)
    end

    Tcp.closed(h)
    nil
  end

  defp spoken!(side), do: error!("SSL_#{side}: another SSLSocket speaks TLS on this socket already")

  # What ssl leaves to this: a certificate that has no name to look at, when names aren't checked;
  # one that signed itself and is among those trusted (its dates and name come next); and keys as
  # short as OpenSSL doesn't take. (`for_`: whose certificate it is)
  defp verify(_, _, {:bad_cert, :hostname_check_failed}, {false, _, _} = state), do: {:valid, state}

  defp verify(cert, der, {:bad_cert, :selfsigned_peer} = bad, {_, ca, for_} = state) do
    cond do
      not Enum.any?(ca, &(der in elem(trusted(&1, for_), 1))) -> {:fail, bad}
      short?(cert) -> {:fail, {:bad_cert, :key_too_short}}
      not speaks_for?(cert, for_) -> {:fail, {:bad_cert, :unsuitable_purpose}}
      true -> {:valid, state}
    end
  end

  defp verify(_, _, {:bad_cert, _} = bad, _), do: {:fail, bad}
  defp verify(_, _, {:extension, _}, state), do: {:unknown, state}
  defp verify(cert, _, _, state), do: if(short?(cert), do: {:fail, {:bad_cert, :key_too_short}}, else: {:valid, state})

  # OpenSSL's security level 2
  defp short?({:OTPCertificate, t, _, _}) do
    case elem(t, 7) do
      {:OTPSubjectPublicKeyInfo, _, {:RSAPublicKey, n, _}} -> n < Bitwise.bsl(1, 2047)
      {:OTPSubjectPublicKeyInfo, _, {:ECPoint, point}} -> byte_size(point) < 32
      _ -> false
    end
  end

  @basic {2, 5, 29, 19}
  @usage {2, 5, 29, 15}
  @purpose {2, 5, 29, 37}
  @any {2, 5, 29, 37, 0}
  defp extension({:OTPCertificate, t, _, _}, id) do
    extensions = elem(t, 10)
    if is_list(extensions), do: Enum.find_value(extensions, fn {:Extension, i, _, v} -> i == id && v end)
  end

  defp purpose?(cert, for_) do
    ids = extension(cert, @purpose)
    ids == nil or @any in ids or if(for_ == :server, do: {1, 3, 6, 1, 5, 5, 7, 3, 1}, else: {1, 3, 6, 1, 5, 5, 7, 3, 2}) in ids
  end

  defp speaks_for?(cert, for_) do
    usage = extension(cert, @usage)
    purpose?(cert, for_) and (usage == nil or Enum.any?([:digitalSignature, :keyEncipherment, :keyAgreement], &(&1 in usage)))
  end

  # Whether what's trusted may sign others: ssl asks that only of the certificates below it
  defp authority?({:OTPCertificate, t, _, _} = cert, for_) do
    usage = extension(cert, @usage)

    ca? =
      case extension(cert, @basic) do
        {:BasicConstraints, ca?, _} -> ca?
        nil -> usage != nil or (elem(t, 1) in [:v1, 0] and :public_key.pkix_is_self_signed(cert))
      end

    ca? and (usage == nil or :keyCertSign in usage) and purpose?(cert, for_) and not short?(cert)
  end

  @doc "Whether the handshake is over within that many seconds (nil: as long as it takes)"
  def over(h, 0), do: Tcp.socket(h) != :handshake

  def over(h, timeout) do
    owner = elem(h, 1)
    ref = :erlang.monitor(:process, owner, alias: :reply_demonitor)
    send(owner, {:over?, ref})

    receive do
      {^ref, :over} -> true
      {:DOWN, ^ref, _, _, _} -> true
    after
      Tcp.ms(timeout) ->
        Process.demonitor(ref, [:flush])
        receive do: ({^ref, :over} -> nil), after: (0 -> nil)
        Tcp.closed(h)
        Deadline.check!()
        false
    end
  end

  @doc "How far the handshake is: nil when none was started, false until it's over, true; raises when it failed"
  def done({:tls, _, table, id} = h, {:sym, side}) do
    case {:ets.lookup(table, :claimed), Tcp.socket(h)} do
      {[], _} ->
        nil

      {[{_, ^id}], :handshake} ->
        false

      {[{_, ^id}], socket} ->
        cond do
          Tcp.tls?(socket) -> true
          (failed = :ets.lookup(table, :failed)) != [] -> raise!("SSL_#{side}", failed[:failed])
          # (another thread is about to start it)
          true -> false
        end

      _ ->
        spoken!(side)
    end
  rescue
    ArgumentError -> RubyError.raise!("IOError", "closed stream")
  end

  def raise!(call, reason), do: error!("#{call}: #{said(reason)}")

  # (as OpenSSL says it, where people look for that)
  defp said(:hostname_mismatch), do: "certificate verify failed (hostname mismatch)"
  defp said(reason) when reason in [:closed, :econnreset], do: "unexpected eof while reading"

  defp said({:tls_alert, {kind, text}}) do
    text = List.to_string(text)
    ours? = text =~ "generated"

    cond do
      ours? and text =~ "hostname_check_failed" -> said(:hostname_mismatch)
      ours? and text =~ "key_too_short" -> "certificate verify failed (certificate key too weak)"
      ours? and text =~ "unsuitable_purpose" -> "certificate verify failed (unsuitable certificate purpose)"
      ours? and text =~ "invalid_key_usage" -> "certificate verify failed (invalid CA certificate)"
      ours? and text =~ "selfsigned_peer" -> "certificate verify failed (self-signed certificate)"
      ours? and (kind == :unknown_ca or text =~ "unknown_ca") -> "certificate verify failed (unable to get local issuer certificate)"
      ours? and kind == :certificate_expired -> "certificate verify failed (certificate has expired)"
      ours? and (kind == :bad_certificate or text =~ "bad_cert") -> "certificate verify failed (#{detail(text)})"
      ours? and kind == :unexpected_message -> "wrong version number (the other side doesn't speak TLS)"
      ours? -> "#{words(kind)} (#{detail(text)})"
      true -> "the other side sent the alert #{words(kind)}"
    end
  end

  # (never the whole of it: ssl's options have the key)
  defp said({:options, {name, _}}) when is_atom(name), do: "ssl doesn't take this #{name}"
  defp said({:options, _, [{name, _} | _]}) when is_atom(name), do: "ssl doesn't take this #{name}"
  defp said(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp said(_), do: "the handshake failed"

  defp words(kind), do: kind |> Atom.to_string() |> String.replace("_", " ")
  # (what comes after "TLS client: In state … - Bad Certificate\n")
  defp detail(text), do: text |> String.split("\n", parts: 2) |> List.last() |> String.replace(~r/\s+/, " ") |> String.trim()

  # ["TLSv1.3", "TLS_AES_256_GCM_SHA384", bits, the protocol ALPN chose]
  def info(h) do
    with true <- done(h, {:sym, "connect"}),
         socket = Tcp.socket(h),
         {:ok, info} <- :ssl.connection_information(socket, [:protocol, :selected_cipher_suite]) do
      suite = info[:selected_cipher_suite]
      bits = with [_, n] <- Regex.run(~r/^aes_(\d+)/, Atom.to_string(suite.cipher)), do: String.to_integer(n), else: (_ -> 256)
      alpn = with({:ok, p} <- :ssl.negotiated_protocol(socket), do: p, else: (_ -> nil))
      [String.replace(Atom.to_string(info[:protocol]), "tlsv", "TLSv"), List.to_string(:ssl.suite_to_openssl_str(suite)), bits, alpn]
    else
      _ -> nil
    end
  end

  def peer_certificate(h) do
    socket = if done(h, {:sym, "connect"}), do: Tcp.socket(h)
    if Tcp.tls?(socket), do: with({:ok, der} <- :ssl.peercert(socket), do: der, else: (_ -> nil))
  end

  # ---- certificates ----

  # {those that may sign others, as ssl takes them; the DERs of all}. The system's are looked at once:
  # each connection would do it for all of them (5 ms)
  defp trusted(true, for_) do
    case {System.get_env("SSL_CERT_FILE"), System.get_env("SSL_CERT_DIR")} do
      {nil, nil} -> cached({for_, :system}, nil, fn -> :public_key.cacerts_get() end)
      {file, dir} -> cached({for_, file, dir}, {stamp(file), stamp(dir)}, fn -> Enum.flat_map(List.wrap(file) ++ hashed(dir), &certificates_of/1) |> Enum.map(&decoded/1) end)
    end
  end

  defp trusted(der, for_) do
    certs = [decoded(der)]
    {for({:cert, _, c} = cert <- certs, authority?(c, for_), do: cert), [der]}
  end

  defp cached(key, stamp, read) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      {^stamp, found} ->
        found

      _ ->
        certs = read.()
        found = {for({:cert, _, c} = cert <- certs, authority?(c, elem(key, 0)), do: cert), for({:cert, der, _} <- certs, do: der)}
        :persistent_term.put({__MODULE__, key}, {stamp, found})
        found
    end
  end

  defp stamp(nil), do: nil
  defp stamp(path), do: with({:ok, s} <- File.stat(path), do: {s.mtime, s.size})
  defp decoded(der), do: {:cert, der, :public_key.pkix_decode_cert(der, :otp)}
  defp certificates_of(file), do: with({:ok, text} <- File.read(file), do: certificates(text), else: (_ -> []))

  @doc "The files of a folder of certificates that OpenSSL would look at: they have a hash for a name (c_rehash)"
  def hashed(nil), do: []
  def hashed(dir), do: for(f <- Enum.sort(with({:ok, l} <- File.ls(dir), do: l, else: (_ -> []))), f =~ ~r/\A[0-9a-f]{8}\.\d+\z/, do: Path.join(dir, f))

  @doc "The DERs of a text's certificates: PEM, or DER itself"
  def certificates(text) do
    case for({:Certificate, der, :not_encrypted} <- :public_key.pem_decode(text), do: der) do
      [] -> if(match?(<<0x30, _::binary>>, text), do: [text], else: [])
      ders -> ders
    end
  end

  # [subject, issuer (each [["CN", "x"]…]), serial, version, not before, not after ([year, …, second])], or nil
  def certificate(der) do
    {:OTPCertificate, t, {:SignatureAlgorithm, _, _} = _algorithm, _} = :public_key.pkix_decode_cert(der, :otp)
    {:OTPTBSCertificate, version, serial, _, issuer, {:Validity, from, to}, subject, _, _, _, _} = t
    [name(subject), name(issuer), serial, %{v2: 1, v3: 2}[version] || 0, time(from), time(to)]
  rescue
    _ -> nil
  end

  def pem(der), do: encode([{:Certificate, der, :not_encrypted}])
  # (without the empty line at its end)
  defp encode(entries), do: String.trim_trailing(:public_key.pem_encode(entries)) <> "\n"

  @names %{
    {2, 5, 4, 3} => "CN", {2, 5, 4, 4} => "SN", {2, 5, 4, 5} => "serialNumber", {2, 5, 4, 6} => "C", {2, 5, 4, 7} => "L", {2, 5, 4, 8} => "ST",
    {2, 5, 4, 9} => "street", {2, 5, 4, 10} => "O", {2, 5, 4, 11} => "OU", {2, 5, 4, 12} => "title", {2, 5, 4, 42} => "GN",
    {2, 5, 4, 97} => "organizationIdentifier", {1, 2, 840, 113549, 1, 9, 1} => "emailAddress", {0, 9, 2342, 19200300, 100, 1, 25} => "DC",
    {0, 9, 2342, 19200300, 100, 1, 1} => "UID", {2, 5, 4, 15} => "businessCategory", {2, 5, 4, 17} => "postalCode",
    {2, 5, 4, 46} => "dnQualifier", {2, 5, 4, 13} => "description", {2, 5, 4, 41} => "name", {2, 5, 4, 43} => "initials",
    {2, 5, 4, 44} => "generationQualifier", {2, 5, 4, 65} => "pseudonym", {1, 3, 6, 1, 4, 1, 311, 60, 2, 1, 1} => "jurisdictionL",
    {1, 3, 6, 1, 4, 1, 311, 60, 2, 1, 2} => "jurisdictionST", {1, 3, 6, 1, 4, 1, 311, 60, 2, 1, 3} => "jurisdictionC"
  }
  defp name({:rdnSequence, parts}) do
    for part <- parts, {:AttributeTypeAndValue, oid, value} <- part do
      [Map.get(@names, oid) || oid |> Tuple.to_list() |> Enum.join("."), text(value), type(oid, value)]
    end
  end

  # its ASN.1 type's number
  defp type(_, {:asn1_OPENTYPE, <<t, _::binary>>}), do: t
  defp type(_, {t, _}), do: %{utf8String: 12, printableString: 19, teletexString: 20, universalString: 28, bmpString: 30}[t]
  defp type(oid, _), do: if(oid in [{1, 2, 840, 113549, 1, 9, 1}, {0, 9, 2342, 19200300, 100, 1, 25}], do: 22, else: 19)

  @doc "A name's value as OpenSSL writes it: in its old form, or in RFC 2253's"
  def escape(v, {:sym, "old"}), do: for(<<c <- v>>, into: "", do: if(c in 0x20..0x7E, do: <<c>>, else: "\\x" <> Base.encode16(<<c>>)))
  def escape(v, _), do: v |> String.replace(~r/([,+"\\<>;])/, "\\\\\\1") |> String.replace(~r/\A([# ])|( )\z/, "\\\\\\1\\2")

  defp text({:asn1_OPENTYPE, <<_, n, v::binary-size(n)>>}) when n < 128, do: v
  defp text({:asn1_OPENTYPE, <<_, 0x81, n, v::binary-size(n)>>}), do: v
  # (as OpenSSL gives them: the two bytes, or four, of each character)
  defp text({:bmpString, chars}), do: for(c <- chars, into: "", do: with({_, _, a, b} <- c, do: <<a, b>>, else: (c -> <<c::16>>)))
  defp text({:universalString, chars}), do: for({a, b, c, d} <- chars, into: "", do: <<a, b, c, d>>)
  defp text({_, v}), do: text(v)
  defp text(v) when is_list(v), do: List.to_string(v)
  defp text(v), do: v

  defp time({:utcTime, [a, b | _] = t}), do: time({:generalTime, if([a, b] >= ~c"50", do: ~c"19", else: ~c"20") ++ t})

  defp time({:generalTime, t}) do
    <<y::binary-4, rest::binary-10, _::binary>> = List.to_string(t)
    [String.to_integer(y) | for(<<n::binary-2 <- rest>>, do: String.to_integer(n))]
  end

  @doc "Whether a certificate is for that host name or address"
  def names(der, host) do
    ip = ip(host)
    :public_key.pkix_verify_hostname(der, [if(ip, do: {:ip, ip}, else: {:dns_id, String.to_charlist(host)})], match())
  end

  # (a certificate's * is any one label, as for https)
  defp match, do: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]

  defp ip(host) do
    case host |> String.trim_leading("[") |> String.trim_trailing("]") |> String.to_charlist() |> :inet.parse_strict_address() do
      {:ok, ip} -> ip
      _ -> nil
    end
  end

  # ---- keys ----

  @forms [:PrivateKeyInfo, :RSAPrivateKey, :ECPrivateKey, :SubjectPublicKeyInfo]

  # [its kind ("RSA", "EC", …), whether it's a private one, the name of its form, DER], or why it can't be read
  def read_key(text, pass) do
    entry =
      case Enum.find(:public_key.pem_decode(text), &(elem(&1, 0) not in [:Certificate, :EcpkParameters, :DHParameter])) do
        nil -> if(match?(<<0x30, _::binary>>, text), do: Enum.find(@forms, &reads?(&1, text)) |> then(&(&1 && {&1, text, :not_encrypted})), else: nil)
        entry -> entry
      end

    case entry do
      nil -> "no key in it"
      {_, _, :not_encrypted} -> key(entry)
      {_, _, _} when pass == nil -> "it needs its password"
      _ -> (k = :public_key.pem_entry_decode(entry, :binary.bin_to_list(pass)); key({elem(k, 0), :public_key.der_encode(elem(k, 0), k), :not_encrypted}))
    end
  rescue
    _ -> "it can't be decoded"
  end

  defp reads?(form, der) do
    kind(:public_key.pem_entry_decode({form, der, :not_encrypted})) != nil
  rescue
    _ -> false
  end

  defp key({form, der, _} = entry) do
    decoded = :public_key.pem_entry_decode(entry)

    case kind(decoded) do
      # (to_pem gives these in the form of their kind, whichever they came in)
      {kind, true} when kind != "PKey" -> [kind, true, Atom.to_string(elem(decoded, 0)), :public_key.der_encode(elem(decoded, 0), decoded)]
      {kind, private?} -> [kind, private?, Atom.to_string(form), der]
      nil -> "a kind that isn't known"
    end
  end

  defp kind(k) when elem(k, 0) == :RSAPrivateKey, do: {"RSA", true}
  defp kind(k) when elem(k, 0) == :RSAPublicKey, do: {"RSA", false}
  defp kind(k) when elem(k, 0) == :ECPrivateKey, do: {if(elem(k, 3) |> edwards?(), do: "PKey", else: "EC"), true}
  defp kind({{:ECPoint, _}, params}), do: {if(edwards?(params), do: "PKey", else: "EC"), false}
  defp kind(_), do: nil

  # (Ed25519 and Ed448 are ECPrivateKeys to public_key)
  defp edwards?({:namedCurve, oid}), do: oid in [{1, 3, 101, 112}, {1, 3, 101, 113}]
  defp edwards?(_), do: false

  def key_pem(form, der), do: encode([{String.to_existing_atom(form), der, :not_encrypted}])

  @doc "Whether a private key is the certificate's"
  def key_of(der, form, key_der) do
    {:OTPCertificate, t, _, _} = :public_key.pkix_decode_cert(der, :otp)
    {:OTPSubjectPublicKeyInfo, _, public} = elem(t, 7)

    case :public_key.pem_entry_decode({String.to_existing_atom(form), key_der, :not_encrypted}) do
      k when elem(k, 0) == :RSAPrivateKey -> match?({:RSAPublicKey, _, _}, public) and elem(public, 1) == elem(k, 2)
      k when elem(k, 0) == :ECPrivateKey -> public == {:ECPoint, point(k)}
      _ -> false
    end
  end

  defp point({:ECPrivateKey, _, _, _, point, _}) when is_binary(point), do: point

  defp point({:ECPrivateKey, _, secret, {:namedCurve, oid}, _, _}) do
    curve = :pubkey_cert_records.namedCurves(oid)
    {point, _} = :crypto.generate_key(if(curve in [:ed25519, :ed448], do: :eddsa, else: :ecdh), curve, secret)
    point
  end

  defp own([cert, chain, form, key]), do: %{cert: [cert | chain], key: {String.to_existing_atom(form), key}}

  # (names that OpenSSL has, for TLS up to 1.2; 1.3's are the ones there are)
  defp ciphers([], _), do: error!("SSL_CTX_set_cipher_list: no cipher match")

  defp ciphers(names, versions) do
    old =
      for n <- names, s = :ssl.str_to_suite(String.to_charlist(n)) do
        if match?({:error, _}, s), do: RubyError.raise!("NotImplementedError", "RuBEAM takes ciphers= by their names, not \"#{n}\""), else: s
      end

    if("tlsv1.3" in versions, do: :ssl.cipher_suites(:default, :"tlsv1.3") |> Enum.filter(&(&1.key_exchange == :any)), else: []) ++ old
  end

  defp error!(message), do: RubyError.raise!("OpenSSL::SSL::SSLError", message)
end

package com.motoerp.system.service;

import com.nimbusds.jose.JWSAlgorithm;
import com.nimbusds.jose.jwk.JWKSet;
import com.nimbusds.jose.jwk.RSAKey;
import com.nimbusds.jose.jwk.source.ImmutableJWKSet;
import com.motoerp.system.api.AuthDtos.ProfileResponse;
import com.motoerp.system.api.AuthDtos.LoginResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.Resource;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.security.converter.RsaKeyConverters;
import org.springframework.security.oauth2.jose.jws.JwsAlgorithms;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.security.oauth2.jwt.NimbusJwtEncoder;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.security.interfaces.RSAPrivateKey;
import java.security.interfaces.RSAPublicKey;
import java.time.Duration;
import java.time.Instant;
import java.util.UUID;

@Service
public class JwtTokenService {

    private final JwtEncoder encoder;
    private final StringRedisTemplate redis;
    private final Duration ttl;

    public JwtTokenService(@Value("${erp.security.jwt.public-key}") Resource publicKeyResource,
                           @Value("${erp.security.jwt.private-key}") Resource privateKeyResource,
                           @Value("${erp.security.jwt.ttl-minutes:120}") long ttlMinutes,
                           StringRedisTemplate redis) throws IOException {
        RSAPublicKey publicKey;
        RSAPrivateKey privateKey;
        try (var publicInput = publicKeyResource.getInputStream();
             var privateInput = privateKeyResource.getInputStream()) {
            publicKey = RsaKeyConverters.x509().convert(publicInput);
            privateKey = RsaKeyConverters.pkcs8().convert(privateInput);
        }
        if (publicKey == null || privateKey == null) {
            throw new IOException("ERP JWT RSA keys are invalid");
        }
        RSAKey jwk = new RSAKey.Builder(publicKey).privateKey(privateKey)
                .algorithm(JWSAlgorithm.RS256).keyID("moto-erp-local").build();
        this.encoder = new NimbusJwtEncoder(new ImmutableJWKSet<>(new JWKSet(jwk)));
        this.redis = redis;
        if (ttlMinutes < 1 || ttlMinutes > 1440) {
            throw new IllegalArgumentException("JWT TTL must be between 1 and 1440 minutes");
        }
        this.ttl = Duration.ofMinutes(ttlMinutes);
    }

    public LoginResponse issue(ProfileResponse profile) {
        Instant issuedAt = Instant.now();
        Instant expiresAt = issuedAt.plus(ttl);
        JwtClaimsSet claims = JwtClaimsSet.builder()
                .issuer("moto-erp")
                .audience(java.util.List.of("moto-erp"))
                .subject(profile.id().toString())
                .claim("username", profile.username())
                .claim("authorities", profile.authorities())
                .id(UUID.randomUUID().toString())
                .issuedAt(issuedAt)
                .expiresAt(expiresAt)
                .build();
        JwsHeader header = JwsHeader.with(() -> JwsAlgorithms.RS256).keyId("moto-erp-local").build();
        String token = encoder.encode(JwtEncoderParameters.from(header, claims)).getTokenValue();
        return new LoginResponse(token, "Bearer", ttl.toSeconds(), expiresAt, profile);
    }

    public void revoke(String jti, Instant expiresAt) {
        Duration remaining = Duration.between(Instant.now(), expiresAt);
        if (!remaining.isNegative() && !remaining.isZero()) {
            redis.opsForValue().set("erp:auth:revoked:" + jti, "1", remaining);
        }
    }
}

//
//  Networking.swift
//  Hydrate
//
//  Created by memz233 on 12/17/26.
//

import Foundation
import SwiftyJSON

enum Networking {
    static func requestJSON(
        _ url: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:]
    ) async -> sending Result<JSON, Error> {
        do {
            let data = try await requestData(url, method: method, parameters: parameters, headers: headers)
            if data.isEmpty && (method == .put || method == .delete) {
                return .success(.null)
            }
            return .success(try JSON(data: data, options: .fragmentsAllowed))
        } catch {
            return .failure(error)
        }
    }
    
    static func requestJSON(
        _ url: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:],
        callback: @escaping @MainActor (JSON, Bool) -> Void
    ) {
        Task { @MainActor in
            switch await requestJSON(url, method: method, parameters: parameters, headers: headers) {
            case .success(let json):
                callback(json, true)
            case .failure(let NetworkError.http(_, data)):
                callback((try? JSON(data: data)) ?? .null, false)
            case .failure:
                callback(.null, false)
            }
        }
    }
    
    static func requestString(
        _ url: String,
        headers: [String: String] = [:]
    ) async -> Result<String, Error> {
        do {
            let data = try await requestData(url, method: .get, parameters: nil, headers: headers)
            guard let string = String(data: data, encoding: .utf8) else {
                throw URLError(.cannotDecodeContentData)
            }
            return .success(string)
        } catch {
            return .failure(error)
        }
    }
    
    static func requestString(
        _ url: String,
        headers: [String: String] = [:],
        callback: @escaping @MainActor (String, Bool) -> Void
    ) {
        Task { @MainActor in
            switch await requestString(url, headers: headers) {
            case .success(let string):
                callback(string, true)
            case .failure:
                callback("", false)
            }
        }
    }
    
    static func requestData(
        _ address: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.allHTTPHeaderFields = headers
        if let parameters {
            let body = parameters.mapValues { $0 ?? NSNull() }
            guard JSONSerialization.isValidJSONObject(body) else { throw NetworkError.invalidParameters }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            throw NetworkError.http(response.statusCode, data)
        }
        return data
    }
    
    static func requestData(
        _ address: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:],
        callback: @escaping @MainActor (Data, Bool) -> Void
    ) {
        Task { @MainActor in
            if let data = try? await requestData(
                address,
                method: method,
                parameters: parameters,
                headers: headers
            ) {
                callback(data, true)
            } else {
                callback(Data(), false)
            }
        }
    }
    
    static func streamRequest(
        _ url: URL,
        headers: [String: String] = [:]
    ) -> AsyncThrowingStream<Data, Error> {
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = headers
        
        return AsyncThrowingStream { continuation in
            let task = URLSession.shared.dataTask(with: request)
            task.delegate = StreamDelegate(continuation: continuation)
            continuation.onTermination = { [weak task] _ in
                task?.cancel()
            }
            task.resume()
        }
    }
    
    enum Method: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }
    
    private final class StreamDelegate: NSObject, URLSessionDataDelegate {
        let continuation: AsyncThrowingStream<Data, Error>.Continuation
        
        init(continuation: AsyncThrowingStream<Data, Error>.Continuation) {
            self.continuation = continuation
        }
        
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse
        ) async -> URLSession.ResponseDisposition {
            if let response = response as? HTTPURLResponse,
               !(200..<300).contains(response.statusCode) {
                continuation.finish(throwing: NetworkError.http(response.statusCode, Data()))
                return .cancel
            }
            return .allow
        }
        
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            continuation.yield(data)
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            continuation.finish(throwing: error)
        }
    }
    
    private enum NetworkError: Error {
        case invalidParameters
        case http(Int, Data)
    }
}
